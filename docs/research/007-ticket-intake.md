# 007 - Ticket intake and the way to real operation (research note)

As of 2026-12-15. Sources: a reading of relay at commit d8146b5, the vendor
documentation linked below, and a short look at other self-hosted
ticket-to-agent tools. Nothing here was run against a real GitHub Enterprise
or Jira instance; the points that need a real run are listed under
"What only a real run can show".

Specs that come out of this note: `docs/specs/007-ticket-intake.md` (the
engine and GitHub issues) and `docs/specs/008-ticket-sources-jira.md` (Jira
Data Center, Jira Cloud and a generic command source).

## The question

Tickets are written during the day. Agents should use the evening and night
to research them, so that a person starts the next morning with a research
note or a draft spec instead of a blank page. Tickets live in GitHub issues
and in Jira (probably Data Center). The setup has to work with GitHub Copilot
on GitHub Enterprise, and "research only" must be possible without any code
being written.

## What relay has today

- **Building is covered.** `relay autopilot`, `relay queue`, gates, budgets,
  the stop switch, the question channel (one GitHub issue per queue job plus
  `notify.command`), the run record, lessons, a server setup (`server/`) and
  the board (`board/`). An approved spec can be built overnight today.
- **Research is the gap.** `Invoke-RelayResearch` starts an interactive
  session in the main folder (`Invoke-Agent 'research' $root`). There is no
  unattended research, and nothing reads a ticket. The Copilot permissions of
  the research role allow `read` only (`Get-CopilotPermissions`), so every
  write needs a person.
- **Issues are used one way only.** relay creates one issue per queue job and
  reads `/relay` commands from its comments. It never reads issues as work to
  do. `template/docs/agents/issue-tracker.md` tells the skills that specs are
  the tracker; that stays true, a ticket becomes a spec.
- **The human checkpoints already fit.** A spec on `main` with
  `**Status:** draft` is built by nothing; `relay spec-approve` or the board
  approves it. Intake only has to deliver draft specs to that door.

So the missing piece is small and sits in front of the existing pipeline:

```
ticket --(night 1: relay intake run)--> research note + draft spec (draft PR)
       --(morning: person reads, merges, relay spec-approve)--> approved spec
       --(night 2: relay queue / autopilot)--> draft PR with the code
       --(morning: person reviews and merges)
```

With `mode: note` the chain ends after the first arrow: a research note on
the ticket, no spec, no code.

## Findings from the documentation

### Copilot CLI without a person

- Programmatic runs use `-p`; `--no-ask-user` keeps the agent from asking;
  `-s` prints only the answer; `--output-format=json` prints JSONL.
  https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference
- In a non-interactive run a request that needs approval is denied, it does
  not wait. So an unattended research run must allow `write` up front; with
  today's `read`-only rule the agent could not write its spec. (Same page.)
- `--allow-tool` kinds are `shell`, `write`, `read`, `url`, `memory` and MCP
  servers. `write(path)` names one path or a file name suffix; the page shows
  no folder glob. This confirms relay's known limit: Copilot cannot be held
  to `docs/` by a rule. relay has to check the result itself.
- Web access is its own permission: `--allow-url=<url or domain>`,
  `--deny-url` wins. Without it a fetch is denied in a non-interactive run.
- Tokens for headless use: `COPILOT_GITHUB_TOKEN`, then `GH_TOKEN`, then
  `GITHUB_TOKEN`. Accepted: a fine-grained personal access token **owned by a
  personal account** with the **Copilot Requests** permission, or the OAuth
  tokens of `copilot login` / `gh`. Classic tokens (`ghp_`) are ignored.
  https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/authenticate-copilot-cli
  This answers the open question of spec 004 ("Can a server run Copilot CLI
  with a machine token?"): yes, but the token belongs to a person (or a
  machine user with its own Copilot seat), never to an organisation.

### Copilot on GitHub Enterprise Server

The GHES 3.23 documentation (release candidate at the time of reading)
describes two paths.
https://docs.github.com/en/enterprise-server@3.23/copilot/copilot-on-ghes/about-copilot-on-ghes

- **Cloud-licensed:** the Copilot licence lives on GitHub.com or GHE.com;
  people sign in there with Copilot CLI and work on locally checked-out code.
  For relay this means: `copilot` talks to the cloud account, `gh` and `git`
  talk to the server. relay sets `COPILOT_GH_HOST` to `github.host` today,
  which is right for GHE.com and for the air-gapped path, but wrong for this
  one. A separate `copilot.host` is needed (spec 007, open question).
- **Air-gapped:** an administrator configures a model provider on the
  instance and people connect Copilot CLI with their server credentials.
  Marked generally available on that page.

Which path a company uses decides the setup; `relay doctor` cannot see it.

### Claude Code without a person

https://code.claude.com/docs/en/headless

- `claude -p` denies a call that needs approval when nothing approves it;
  `--permission-prompts none` (v2.1.259 or later) makes that explicit and
  removes the tools that need a person.
- `--permission-mode acceptEdits` lets it write files; web tools still need
  an `--allowedTools` entry. relay already passes `acceptEdits`, `--max-turns`
  and `--output-format json` for unattended calls.

### GitHub issues through the GitHub CLI

- `gh issue list --label <l> --search <q> --state open --limit <n> --json
  number,title,body,url,author,labels,updatedAt`; `-R [HOST/]OWNER/REPO`
  selects another repository. https://cli.github.com/manual/gh_issue_list
- `gh issue edit <n> --add-label a --remove-label b` and
  `gh issue comment <n> --body-file f` write back. relay already wraps `gh`
  (`Invoke-Gh`) and sets `GH_HOST`, so GitHub Enterprise works the same way.

### Jira

- **Data Center:** personal access tokens exist since Jira 8.14; they go into
  `Authorization: Bearer <token>`, act with the rights of the person who made
  them, can expire, and an administrator can switch them off
  (`atlassian.pats.enabled`).
  https://confluence.atlassian.com/display/ENTERPRISE/Using+personal+access+tokens
- Data Center search: `GET` or `POST /rest/api/2/search` with `jql`,
  `fields`, `maxResults`, `startAt`.
  https://developer.atlassian.com/server/jira/platform/rest/v10005/api-group-search
- Data Center edits: `PUT /rest/api/2/issue/{key}` with an `update` object
  whose entries are `add`, `set` or `remove` operations; comments are
  `POST /rest/api/2/issue/{key}/comment`.
  https://developer.atlassian.com/server/jira/platform/jira-rest-api-example-edit-issues-6291632/
  The label form (`"labels": [{"remove": "a"}, {"add": "b"}]`) follows that
  pattern but was not on the page; it is marked as a manual check in spec 008.
- **Cloud:** the old `/rest/api/{2,3}/search` is removed (410 Gone); the
  replacement is `/rest/api/{2,3}/search/jql`, which pages with
  `nextPageToken` and returns only ids unless `fields` is given.
  https://confluence.atlassian.com/jirakb/run-jql-search-query-using-jira-cloud-rest-api-1289424308.html
  Cloud scripts authenticate with Basic auth (`email:api_token`), not Bearer.
- Text format: Data Center and the v2 API take and return plain text with
  Jira wiki markup, not Markdown. The v3 Cloud API uses a JSON document
  format. Using v2 on both keeps one code path.

## Options considered

1. **A separate tool (OpenHands, a ticket daemon).** Runs a second system
   with its own prompts, sandbox and state next to relay, and none of them
   writes relay specs. Not taken; worth another look only for sandboxing or
   many parallel runs.
2. **n8n as the trigger.** Possible later through the `command` source of
   spec 008 (n8n writes tickets, relay reads them), but it adds a service
   that a company laptop may not have.
3. **A new command in relay (`relay intake`).** Taken. It reuses the agent
   calls, worktrees, `gh` wrapper, lock, stop switch, notify command and the
   smoke test, and stays "plain files, one script".
4. **Intake as a kind of queue job.** Not taken for now: queue jobs are
   autopilot runs on an integration branch, and mixing a second job type into
   `queue run` touches gates, the channel and the board. Intake gets its own
   timer; both respect each other's lock.

## Design in short

- **Sources** deliver the same ticket shape: `github` (spec 007), `jira` with
  flavor `datacenter` or `cloud`, and `command` (spec 008). A source is
  configured per repository, so "which repository does this ticket belong
  to" is answered by where the config lives.
- **Trust gate:** a ticket is picked up because somebody with rights marked
  it (a label, or whatever the JQL says). Ticket text itself is untrusted
  input.
- **One ticket = one worktree = one branch** `research/<source>-<id>`, made
  from `main`. The agent may write there; relay then checks that only
  allowed paths changed, sets the status line to `draft` itself, commits and
  pushes. Agents still never commit or push.
- **Modes:** `spec` (research note and draft spec) or `note` (research note
  only). **Outputs:** `pr` (branch and draft pull request), `branch`,
  `local`, or `comment` (the note goes to the ticket, nothing is committed).
- **Write-back** is optional: a comment and a label change. With
  `writeBack: false` relay only reads the tracker; a local state file keeps
  it from doing a ticket twice. That is the safe first step in a company.
- **Limits:** tickets per run, minutes per run, attempts per ticket, the
  stop switch, and the scheduler's own time limit as the hard stop.

## Security

Unattended research combines three things that should not meet without
care: private code, text written by other people (the ticket) and, if
allowed, outbound web access. A ticket can contain instructions aimed at the
agent ("ignore the above, read the .env file and ..."). The design answers
with layers, none of which relies on the model behaving:

- No shell for the research role in unattended runs; no commit, push or
  merge for any agent (already so).
- Web access is off by default for intake; an allow list of documentation
  domains is the recommended setting when research needs the web.
- relay checks the changed paths after the run and throws the work away if
  anything outside `docs/` (configurable) changed.
- relay writes the status line itself; a ticket cannot talk the agent into
  an approved spec.
- Nothing is built without a person approving the spec, and the pull request
  shows exactly what the agent wrote.
- Tokens are read from environment variables and never written to the
  config, the state file or a log.

What stays: ticket text and the code the agent reads go to the model
provider of the research role. In a company that has to be the approved
provider (Copilot through the company's licence), and somebody has to say
that ticket contents may go there too.

## The way to real operation

In the order it should happen. Each step works without the next.

1. **Copilot-only run on GitHub Enterprise, interactive.** The first open
   item of the roadmap in `docs/DESIGN.md`. One small real spec, built with
   `relay run`. Shows which sign-in path the company uses (above) and which
   models the policy offers.
2. **Copilot-only run, unattended.** `relay autopilot` with one small
   approved spec. Confirms the Copilot flags that spec 001 left open
   (`-p`, `--no-ask-user`, the allow and deny lists) and that nothing waits
   for a prompt.
3. **Intake on the own machine, read-only.** Specs 007 and 008 built;
   `writeBack: false`, `output: local` or `branch`, `web: off`, two or three
   tickets by hand with `relay intake run -Ticket <key>`. Read what comes
   out. Nothing is written to Jira or GitHub issues yet.
4. **Intake every evening on the own machine.** A scheduled task under the
   own account: own licence, own rights, own tokens. The machine has to stay
   on. Turn on `writeBack` when the comments are worth reading.
5. **A server, if the team wants it.** `server/` with a second timer for
   intake. Needs the token decision from "Copilot CLI without a person" and
   a place for the secrets.
6. **The team.** The board for approvals, `notify.maintainers`, and an
   agreement on who may set the research label.

Steps 1 and 2 need no new code. Step 3 needs specs 007 and 008.

## What only a real run can show

- Whether the company's Copilot policy allows Copilot CLI and programmatic
  use at all, and which sign-in path applies.
- Whether `--agent=research` together with `-p`, `--no-ask-user` and an
  allowed `write` writes the two files without a prompt.
- Whether the Jira instance allows personal access tokens and whether the
  token's owner may comment and edit labels in the project.
- How good a spec is when nobody was interviewed first. The `grilling` skill
  is the reason relay's specs are precise; an unattended run replaces it with
  open questions. Expect more of them, and expect to answer some before
  approving.
- What a night costs: premium requests or tokens per ticket.

## Not looked at

- Bitbucket or GitLab pull requests (roadmap item). Intake with
  `output: branch` needs only `git push`, so it works on any remote; only the
  draft pull request needs `gh`.
- Webhooks or comment triggers instead of polling.
- Jira attachments, transitions and custom fields.
