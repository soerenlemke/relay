# 008 - Ticket sources: Jira (Data Center, Cloud) and a command

**Status:** approved (2026-12-16, Sören Lemke: All open questions with their recommendation (decision given to Claude in chat, entered by Claude))
**Research note:** docs/research/007-ticket-intake.md

## Goal

`relay intake` (spec 007) also reads tickets from Jira Data Center and Jira
Cloud, and from any other tracker through a command, and can write its
result back there. A team whose tickets live in Jira gets the same evening
research as one that uses GitHub issues, and can start read-only.

## Out of scope

- Jira attachments, transitions (moving a ticket to another status), custom
  fields, sub-tasks and links.
- OAuth for Jira; tokens come from environment variables.
- Rendering Markdown perfectly in Jira; a small converter covers what relay's
  own summaries use.
- Other trackers as built-in types (Azure Boards, Linear, GitLab, Bitbucket
  issues): the `command` source covers them.
- A Jira issue as the question channel of a queue job (spec 004 uses a
  GitHub issue).

## Context

This spec is built after spec 007. Spec 007 changes `scripts/relay.ps1`,
`tests/smoke.ps1`, `tests/stubs/gh.ps1`, `docs/INTAKE.md` and `README.md`
first. Read each file before changing it; where it differs from the
description below, make the smallest fitting change and say so under
"Implementation notes".

- From spec 007: `Get-IntakeSources` (normalised sources, throws on an
  unknown type), `Get-IntakeTickets` (a `switch` on the source type),
  `Send-TicketComment $ticket $text` and `Set-TicketDone $ticket` (a `switch`
  on the source type), the ticket shape `key, source, id, title, body, url,
  author, labels, updated`, the state map `.relay/intake.json`, the single
  ticket lookup of `relay intake run -Ticket <key>`, and `relay doctor`'s
  intake lines.
- Jira facts with their sources are in the research note under "Jira": Data
  Center takes a personal access token as `Authorization: Bearer`, searches
  with `/rest/api/2/search`, and uses wiki markup in text fields. Cloud
  removed `/rest/api/2/search`; the replacement is `/rest/api/2/search/jql`
  with `nextPageToken`, and scripts use Basic auth with `email:api_token`.
- relay never stores credentials (`server/README.md`, `Invoke-NotifyCommand`):
  values come from the environment of the process.
- `Invoke-NotifyCommand` shows how relay runs a configured command: split on
  spaces, no shell, text on standard input, errors become a line in the
  output.
- Windows PowerShell 5.1: `Invoke-RestMethod` needs TLS 1.2 switched on
  (`[Net.ServicePointManager]::SecurityProtocol`), sends a string body in
  Latin-1 unless the body is given as UTF-8 bytes, and has no
  `-SkipHttpErrorCheck`; the status code of a failed call is in
  `$_.Exception.Response`.
- `tests/smoke.ps1` uses no network. A stub HTTP server on `localhost`
  stays inside that rule.

Source configuration this spec adds (in `intake.sources`):

```json
{ "type": "jira", "name": "jira", "baseUrl": "https://jira.example.com",
  "flavor": "auto", "jql": "labels = relay-research AND statusCategory != Done",
  "label": "relay-research", "tokenEnv": "RELAY_JIRA_TOKEN",
  "userEnv": "RELAY_JIRA_USER", "commentFormat": "markup", "limit": 30 }

{ "type": "command", "name": "tracker",
  "list": "pwsh -NoProfile -File tools/tickets.ps1",
  "done": "pwsh -NoProfile -File tools/ticket-done.ps1" }
```

## Tasks

### [ ] Task 1 - Jira HTTP helper and a stub Jira server for the smoke test

- **Files:** `scripts/relay.ps1` (modify), `tests/stubs/jira-server.ps1`
  (create), `tests/smoke.ps1` (modify)
- **Do:** `Get-JiraFlavor $source` returns `cloud` or `datacenter`: the
  configured `flavor`, or for `auto` (default) `cloud` when the host of
  `baseUrl` ends with `.atlassian.net`, else `datacenter`. `Invoke-JiraApi
  $source $method $path $body` calls the address made of `baseUrl` (without
  a trailing slash) and `$path` with `Invoke-RestMethod`: header `Accept:
  application/json`; for `datacenter` the header `Authorization` is `Bearer`
  plus the token; for `cloud` it is `Basic` plus the Base64 form of
  `user:token` (UTF-8); the token is the value of the
  environment variable named by `tokenEnv` (default `RELAY_JIRA_TOKEN`), the
  user that of `userEnv` (default `RELAY_JIRA_USER`); a `$body` is sent as
  JSON (`ConvertTo-Json -Depth 8 -Compress`) in UTF-8 bytes with
  `Content-Type: application/json`. It switches TLS 1.2 on first. It returns
  `@{ ok; status; data; error }` and never throws for an HTTP error: `error`
  is the status code plus Jira's `errorMessages` when the answer has them. A
  missing token (or a missing user for `cloud`) gives `ok = $false` with
  "environment variable <name> is not set" and makes no request. The token
  and the header value never appear in any message. `Get-IntakeSources`
  accepts the type `jira` and requires `baseUrl` and `jql`.
  `tests/stubs/jira-server.ps1 -Port <n> -Dir <folder>` listens with
  `System.Net.HttpListener` on `http://localhost:<n>/`, appends one line
  `jira|<method>|<path and query>|<auth scheme>|<body on one line>` per
  request to `$env:RELAY_STUB_LOG`, answers `GET` and `POST` on a path with
  the file `<Dir>/<path with every character outside [A-Za-z0-9] replaced by
  _>.json` (404 with `{"errorMessages":["not found"]}` when it is missing),
  answers `PUT` with 204, and stops on `GET /stop`. The smoke test starts it
  as a separate PowerShell process on a free port, waits until `GET
  /rest/api/2/serverInfo` answers, and stops it in a `finally`.
- **Tests at:** the stub server itself in this task (it starts, answers a
  fixture and stops); `Invoke-JiraApi` is tested through `relay intake
  list` with a `jira` source in Task 2, so build Task 1 and 2 in order.
- **Model:** strong
- **Acceptance:**
  - [ ] Smoke: the stub server answers `GET /rest/api/2/serverInfo` with the fixture and logs `jira|GET|/rest/api/2/serverInfo|...`; after `GET /stop` its process has ended.
  - [ ] Smoke: a `jira` source without `baseUrl` makes `relay intake list` fail with a message that names `baseUrl`.
  - [ ] Smoke, on Windows PowerShell 5.1 and PowerShell 7 on Windows and Linux (the CI matrix): the stub server section passes.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

### [ ] Task 2 - Read tickets from Jira Data Center

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** `Get-JiraTickets $source` for the flavor `datacenter`: `POST
  /rest/api/2/search` with the body `{ "jql": <jql>, "fields": ["summary",
  "description", "labels", "reporter", "updated"], "maxResults": <limit,
  default 30> }`. Each issue becomes a ticket: `key` is the source name, a
  colon and the issue key; `id` is the issue key (e.g. `ABC-123`); `title`
  is `fields.summary`; `body` is `fields.description` (empty string when
  null); `url` is `baseUrl` plus `/browse/` plus the issue key; `author` is
  `fields.reporter.displayName`; `labels` and `updated` come from the fields
  of the same name. A failed call prints
  "jira source <name>: <error>" as a warning and returns no tickets (other
  sources still run). Add the case `jira` to `Get-IntakeTickets`. The single
  ticket lookup for `-Ticket <name>:<issue key>` is a `GET` on
  `/rest/api/2/issue/` plus the issue key, with the query
  `fields=summary,description,labels,reporter,updated`.
  The issue key must match `^[A-Za-z][A-Za-z0-9_]*-\d+$` before it is put
  into a path.
- **Tests at:** `relay intake list` and `relay intake run -Ticket jira:ABC-1`
  against the stub server with fixtures for the search and the issue.
- **Acceptance:**
  - [ ] Smoke: `relay intake list` shows `jira:ABC-1` and `jira:ABC-2` as `new`; the stub log has `jira|POST|/rest/api/2/search|Bearer|` with the configured JQL in the body.
  - [ ] Smoke: with the token variable unset, `relay intake list` prints "environment variable RELAY_JIRA_TOKEN is not set", shows the tickets of the `github` source and exits with 0; the stub log has no request.
  - [ ] Smoke: `relay intake run -Ticket jira:ABC-1` with `writeBack` false researches it: branch `research/jira-abc-1`, `.relay/ticket.md` content reaches the agent (the prompt is in the stub log), state `researched`; the stub log has no `PUT` and no comment `POST`.
  - [ ] Smoke: `relay intake run -Ticket "jira:../x"` is refused before any request.
  - [ ] Smoke: the token value appears nowhere in the output or the stub agent log.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

### [ ] Task 3 - Write back to Jira: comment and labels

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** `ConvertTo-JiraMarkup $markdown` converts line by line: `# `, `## `,
  `### ` at the start of a line to `h1. `, `h2. `, `h3. `; a leading `- ` to
  `* ` (two spaces of indent become `** `); `**text**` to `*text*`;
  `` `text` `` to `{{text}}`; `[text](url)` to `[text|url]`; lines between
  ``` fences are wrapped in `{code}` ... `{code}` and not converted. Add the
  case `jira` to `Send-TicketComment`: `POST
  /rest/api/2/issue/<key>/comment` with `{ "body": <text> }`, where the text
  is `ConvertTo-JiraMarkup` of the Markdown with `commentFormat` `markup`
  (default), or `{noformat}` + the Markdown + `{noformat}` with `noformat`.
  The first line is "relay:" instead of the HTML marker (Jira would show
  it). Texts longer than 30000 characters are cut with a last line "(cut,
  see the branch)". Add the case `jira` to `Set-TicketDone`: when the source
  has a `label`, `PUT /rest/api/2/issue/<key>` with `{ "update": { "labels":
  [ { "remove": <label> }, { "add": <doneLabel> } ] } }`; without a `label`
  only `add`. A `doneLabel` or `label` with a space throws at the start
  (Jira labels have none). Failures are warnings as in spec 007, Task 6.
- **Tests at:** `ConvertTo-JiraMarkup` through the comment body in the stub
  log; the `PUT` line of the stub log.
- **Acceptance:**
  - [ ] Smoke: after `relay intake run -Ticket jira:ABC-1` with `writeBack` true, the stub log has `jira|POST|/rest/api/2/issue/ABC-1/comment|Bearer|` with a body that starts with "relay:" and contains `h2.` or `*` list lines, and no `##`.
  - [ ] Smoke: the stub log has `jira|PUT|/rest/api/2/issue/ABC-1|Bearer|` with `"remove":"relay-research"` and `"add":"relay-researched"`.
  - [ ] Smoke: with `commentFormat` `noformat` the body contains `{noformat}` and the unchanged `##` heading.
  - [ ] Smoke: `"doneLabel": "relay done"` with a `jira` source fails at the start.
  - [ ] Smoke: `mode` `note` with `output` `comment` posts the research note to `ABC-1` and leaves no branch.
  - [ ] (manual) On a real Jira Data Center project: the comment renders with headings and lists, and the label change shows in the issue history.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

### [ ] Task 4 - Jira Cloud

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** For the flavor `cloud`, `Get-JiraTickets` uses `POST
  /rest/api/2/search/jql` with `{ "jql", "fields" (as in Task 2),
  "maxResults" }` and follows `nextPageToken` (sent back as
  `"nextPageToken"` in the next body) until the answer has none or `limit`
  tickets are collected. Everything else (single issue, comment, labels,
  ticket shape) uses the same `/rest/api/2/` paths as Data Center; the
  authentication differs only inside `Invoke-JiraApi` (Task 1).
- **Tests at:** `relay intake list` against the stub server with a source
  whose `flavor` is `cloud` and two fixture pages.
- **Acceptance:**
  - [ ] Smoke: with `flavor` `cloud`, the stub log has `jira|POST|/rest/api/2/search/jql|Basic|` and no request to `/rest/api/2/search` without `/jql`.
  - [ ] Smoke: with `RELAY_JIRA_USER` unset and `flavor` `cloud`, the warning names `RELAY_JIRA_USER` and no request is made.
  - [ ] Smoke: with `flavor` `auto` and the stub's `http://localhost:<port>` as `baseUrl`, the Data Center path `/rest/api/2/search` is called with `Bearer`.
  - [ ] Smoke: with `flavor` `auto`, `baseUrl` `https://acme.atlassian.net` and `RELAY_JIRA_USER` unset, the warning names `RELAY_JIRA_USER` (so `cloud` was detected) and no request is made.
  - [ ] (manual) On a real Jira Cloud site with an API token: `relay intake list` shows the labelled issues with title and description.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

### [ ] Task 5 - The `command` source

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify),
  `tests/stubs/tickets.ps1` (create)
- **Do:** `Invoke-IntakeCommand $commandLine $stdinText` runs a configured
  command as `Invoke-NotifyCommand` does (split on whitespace, no shell,
  optional text on standard input in UTF-8) and returns `@{ code; output }`.
  `Get-CommandTickets $source` runs `list` and reads its standard output as
  a JSON array of objects with `id` (required, a string of `[A-Za-z0-9._-]`,
  other ids are skipped with a warning), `title`, `body`, `url`, `author`,
  `updated` (all optional); the ticket key is `"<source name>:<id>"`. A
  failing command or output that is not JSON is a warning with the first
  line of the output, and no tickets. For this source type,
  `Send-TicketComment` and `Set-TicketDone` together make one call of the
  `done` command after the ticket is finished, with one JSON object on
  standard input: `{ "id", "state" ("researched" or "failed"), "spec",
  "branch", "pr", "reason", "comment" (the text spec 007 would post) }`.
  Without a `done` command the source is read-only. `-Ticket <name>:<id>`
  looks the ticket up in the `list` output. `tests/stubs/tickets.ps1` prints
  the file named by `RELAY_STUB_TICKETS` for `list`, and for `done` appends
  `tickets|done|<stdin on one line>` to the stub log.
- **Tests at:** `relay intake list` and `relay intake run` with a `command`
  source that points at `tests/stubs/tickets.ps1`.
- **Acceptance:**
  - [ ] Smoke: `relay intake list` shows `tracker:T-7` from the stub's JSON.
  - [ ] Smoke: after a run, the stub log has one `tickets|done|` line whose JSON has `"id":"T-7"`, `"state":"researched"` and a non-empty `comment`.
  - [ ] Smoke: without `done`, the run succeeds and makes no second command call.
  - [ ] Smoke: a `list` command that prints "boom" and exits with 1 gives a warning with "boom" and exit code 0 for `relay intake list`.
  - [ ] Smoke: an entry with the id `a b` is skipped with a warning.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

### [ ] Task 6 - Doctor checks for Jira and command sources

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** `relay doctor` per `jira` source: `FAIL` when the token variable
  (or, for `cloud`, the user variable) is not set; else `GET
  /rest/api/2/myself`: `ok` with the flavor and the account's display name,
  or `FAIL` with the error; `WARN` when `baseUrl` does not start with
  `https://` (except `http://localhost`). Per `command` source: `ok` when
  the first word of `list` is found (`Get-Command`), else `FAIL`; a line
  that says whether it is read-only.
- **Tests at:** the output of `relay doctor` against the stub server.
- **Acceptance:**
  - [ ] Smoke: with the stub server and a `myself` fixture, `relay doctor` prints an `ok` line with `datacenter` and the display name.
  - [ ] Smoke: with the token variable unset, `relay doctor` exits with 1 and names the variable.
  - [ ] Smoke: `baseUrl` `http://jira.example.com` gives a WARN line; `http://localhost` with the stub's port does not.
  - [ ] Smoke: a `command` source whose `list` starts with `no-such-tool` gives a FAIL line.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

### [ ] Task 7 - Documentation for Jira and command sources

- **Files:** `docs/INTAKE.md` (modify), `README.md` (modify),
  `server/README.md` (modify)
- **Do:** `docs/INTAKE.md` gets the sections "Jira" (the source keys with
  defaults as a list; how to make a personal access token on Data Center
  and an API token on Cloud, with the links from the research note; the
  token needs only the rights of a normal user in the project: browse,
  comment, edit; where to put it on Windows:
  `[Environment]::SetEnvironmentVariable('RELAY_JIRA_TOKEN', 'the-token', 'User')`
  and that a scheduled task under the same account sees it; "Start
  read-only": `writeBack` false; wiki markup and `commentFormat`) and "Other
  trackers" (the `command` source with the JSON shapes of `list` and `done`
  and an example script of about twenty lines). `server/README.md`:
  `RELAY_JIRA_TOKEN` (and `RELAY_JIRA_USER`) in the env file. `README.md`:
  Jira and the command source named in the intake line.
- **Tests at:** none (documentation only); the smoke test must still pass.
- **Acceptance:**
  - [ ] `docs/INTAKE.md` names every key of the two source examples in this spec's Context.
  - [ ] The example script in "Other trackers" prints valid JSON when run with `pwsh -NoProfile -File`.
  - [ ] `pwsh -File tests/smoke.ps1` passes.

## Open questions

- **Decided (2026-12-16, Sören Lemke):** All open questions with their recommendation (decision given to Claude in chat, entered by Claude)
- **API version for Jira Cloud:** Recommendation: v2 paths for both flavors.
  Text is plain there, so one converter and one code path serve both. v3
  would need the JSON document format for comments.
- **Markdown in Jira comments:** Recommendation: the small converter
  (`commentFormat: markup`), with `noformat` as the escape hatch. Posting
  Markdown as it is looks broken in Data Center.
- **Removing the label needs the label name:** the JQL cannot be parsed
  safely. Recommendation: an optional `label` key on the source; without it
  relay only adds `doneLabel`, and the JQL should then exclude it (`AND
  labels != relay-researched`).
- **Stub server on Windows PowerShell 5.1:** `HttpListener` on a `localhost`
  prefix needs no administrator rights, but a locked-down CI image could
  still refuse it. Recommendation: build it with the stub server; if the 5.1
  job cannot listen, read fixtures from a folder named by an environment
  variable inside `Invoke-JiraApi` instead (a test knob like
  `RELAY_LOCK_POLL_SECONDS`) and say so in the implementation notes.
- **Self-signed company certificates:** Recommendation: no switch to skip
  certificate checks. The machine's certificate store has to trust the
  company's CA, as it does for the browser.
- **Rate limits and large result sets:** Recommendation: `limit` (default
  30) per source and one search per run are far below any limit; no retry
  logic in this spec.

## Implementation notes

