# 005 - relay board: live, clickable, for teams

**Status:** approved (2026-12-09, by the maintainer by voice: all open questions with their recommendations)
**Research note:** none yet; decisions from the maintainer on 2026-12-09 (voice): TypeScript, all four action areas in the first version, two roles

## Goal

`relay board` is a small web service that a team uses every day to run relay:
it shows the state live (runs, queue, specs, gates, questions, results) and
lets people act on it with a click: open a gate, answer a question or accept
its recommendation, queue a spec, start a run, pull the emergency brake,
decide a spec's open questions and approve it, look at each task's diff and
tick the manual checks. Everyone who is logged in sees everything; only
maintainers act. It runs next to the relay runner from spec 004, locally, on a
server or inside a company network, and it holds no logic of its own: every
action is a relay command, so the board, the command line and the question
channel always agree.

## Out of scope

- Own user accounts or password reset. Login comes from the company's proxy
  (single sign-on) or from a short list of users with password hashes.
- Editing code or specs in the browser beyond deciding open questions and the
  status line.
- Merging into `main` from the board: it links to the pull request.
- Several repositories in one board (one board per repository for now).

## Context

- Stack (maintainer's decision): TypeScript on Node 24, Hono for the server,
  React with Vite for the page, Server-Sent Events for live updates, Vitest and
  Playwright (390 and 1366 px) for tests. The code lives in `board/` with its
  own `package.json`; the rest of relay stays PowerShell.
- The board calls relay, never git or the agents directly: `relay state
  -Json` for reading (Task 1), and the commands from spec 004 (`queue add`,
  `queue run`, `approve`, `stop`) plus `answer` and `spec-approve` (Task 2) for
  actions. A config value `RELAY_CMD` (default `pwsh -NoProfile -File
  scripts/relay.ps1`) lets tests use a stub.
- Builds on spec 004 Tasks 1 to 6 (queue, gates, question channel, budgets and
  stop, run record, container). Spec 004 Task 7 (static dashboard behind
  Caddy) is replaced by Task 10 here. The static `relay dashboard` (spec 003)
  stays for people without Node.
- Security baseline: the board is never reachable without a login; it binds to
  `127.0.0.1` unless configured; every action checks the role, the `Origin`
  header and a same-site session cookie; every action is written to an audit
  log with the person, time and command.

## Tasks

### [x] Task 1 - `relay state -Json`

- **Files:** `scripts/relay.ps1` (modify), `board/STATE.md` (create),
  `tests/smoke.ps1` (modify)
- **Do:** Move the collection part of `Invoke-RelayDashboard` into
  `Get-RelayState` and add the command `state` with `-Json`, which prints one
  JSON object: `generated`, `repo`, `branch`, `mainBranch`, `notes`, `locks`,
  `stop` (from spec 004), `queue` (jobs, empty without spec 004), `specs`
  (number, name, title, status, group, tasks with number, title, done, model,
  acceptance items with text, done and manual flag; open questions with line,
  text, decided and recommendation), `gates` (waiting approvals), `questions`
  (open lines with spec and task), `log`, `runs` (from `runs.jsonl`), `commits`
  (sha, date, subject, spec and task parsed from the subject), `ci`, `pr` (URL
  if known). `relay dashboard` renders from the same object. `board/STATE.md`
  documents every field; field names are stable.
- **Tests at:** `relay state -Json` output parsed in `tests/smoke.ps1`.
- **Model:** strong
- **Acceptance:**
  - [x] After the autopilot block, the JSON parses and lists spec 004 with two
        done tasks, an acceptance item with `manual: true`, a log line and a
        commit with `spec: "004"` and `task: 2`
  - [x] `relay dashboard` output is unchanged for the existing checks
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 2 - Commands the board needs: `answer`, `spec-approve`

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** `relay answer 004-t2 "<text>" -By "<name>"` appends the answer under
  the question in `QUESTIONS.md` on the integration branch (commit, push per
  push mode) and stores it in `.relay/answers.json` for the next build prompt
  of that task (same store as the `/relay answer` comment of spec 004).
  `relay spec-approve 007 -Decision "<text>" -By "<name>"` checks the spec
  (`relay check` without FAIL), sets `**Status:** approved (<date>, <name>:
  <decision>)`, adds `- **Decided (<date>, <name>):** <decision>` as the first
  bullet of "Open questions", commits on `main` with the person as author
  (`-By` as `Name <email>` when it looks like one) and pushes. It refuses when
  the working tree of `main` is dirty or the spec is already approved.
- **Tests at:** both commands in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] `spec-approve` on a draft spec: status line and Decided bullet as
        described, one commit on `main` on the remote with the given author
  - [x] `spec-approve` on a spec with a FAIL in `relay check` refuses and
        changes nothing
  - [x] `answer` adds the text to `QUESTIONS.md` on the branch and to
        `.relay/answers.json`
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 3 - Board server: config, login, roles, security

- **Files:** `board/package.json` (create), `board/tsconfig.json` (create),
  `board/src/server/config.ts` (create), `board/src/server/auth.ts` (create),
  `board/src/server/app.ts` (create), `board/src/server/main.ts` (create),
  tests next to each file
- **Do:** Config from environment: `RELAY_BOARD_BIND` (default `127.0.0.1`),
  `RELAY_BOARD_PORT` (default `8080`), `RELAY_REPO` (path), `RELAY_CMD`,
  `RELAY_BOARD_AUTH` (`password` or `proxy`; no default: the server refuses to
  start without it), `RELAY_BOARD_USERS` (`name:bcrypt-hash` list, for
  `password`), `RELAY_BOARD_PROXY_USER_HEADER` (default `X-Forwarded-Email`)
  and `RELAY_BOARD_TRUSTED_PROXY` (addresses whose header is believed; with
  `proxy` and no trusted address the server refuses to start),
  `RELAY_BOARD_MAINTAINERS` (names or emails that may act). Login page for
  `password` with a signed, `HttpOnly`, `SameSite=Strict` session cookie
  (secret from `RELAY_BOARD_SECRET`, at least 32 characters) and a rate limit
  on failed logins. `GET /api/me` returns name and role (`maintainer` or
  `viewer`). Every `POST` checks the session, the role and that `Origin`
  matches the board's own address. Security headers (CSP without inline
  scripts, no framing, `nosniff`, `no-store` for API answers). `/health`
  without login.
- **Tests at:** Hono app with `app.request()` in Vitest.
- **Model:** strong
- **Acceptance:**
  - [x] Start without `RELAY_BOARD_AUTH`, or `proxy` without a trusted proxy:
        exits with a clear message
  - [x] Wrong password: 401 and after 10 tries 429; right password: cookie
        with `HttpOnly` and `SameSite=Strict`
  - [x] Proxy header from an untrusted address is ignored (401)
  - [x] A viewer gets 403 on every `POST`; a `POST` with a foreign `Origin` gets
        403
  - [x] `npm test`, `npm run lint`, `npm run typecheck` in `board/` pass

### [x] Task 4 - Live state: polling, file watch, Server-Sent Events

- **Files:** `board/src/server/state.ts` (create), `board/src/server/events.ts`
  (create), `board/src/server/app.ts` (modify), tests
- **Do:** A state service runs `RELAY_CMD state -Json` at most every
  `RELAY_BOARD_REFRESH` seconds (default 10), at once after an action, and when
  files under `.relay/` or `.git/refs/` change (debounced 1 s). It keeps the
  last good state and an error note if a call fails. `GET /api/state` returns
  it; `GET /api/events` is an SSE stream that sends the full state on connect
  and a new one whenever it changes, with a heartbeat every 25 s. Only one
  relay call runs at a time.
- **Tests at:** state service with a stub `RELAY_CMD` (a Node script that
  prints fixture JSON) in Vitest.
- **Acceptance:**
  - [x] Two clients on `/api/events` both get the new state after the stub's
        output changes
  - [x] A failing call keeps the last state and adds an error note
  - [x] Never two relay calls at once (counter in the stub)
  - [x] `npm test` in `board/` passes

### [x] Task 5 - Actions API and audit log

- **Files:** `board/src/server/actions.ts` (create), `board/src/server/app.ts`
  (modify), tests
- **Do:** `POST /api/actions/<name>` for `queue-add` (specs, branch),
  `run-now` (starts `queue run` in the background; refuses while a run holds
  the lock), `stop`, `stop-clear`, `gate-approve` (spec-task),
  `question-answer` (spec-task, text), `question-accept` (spec-task: answer
  "Recommendation accepted"), `spec-approve` (spec, decision text). Each input
  is validated (spec `^\d{3}$`, spec-task `^\d{3}-t\d+$`, branch `^[\w./-]+$`
  without `..`, text up to 2,000 characters), passed as separate arguments
  (never through a shell) with `-By` set to the logged-in person. The answer
  is the command's exit code and the last lines of its output. Every action
  is appended to `.relay/board/audit.jsonl` (time, person, action, arguments,
  result) and triggers a state refresh.
- **Tests at:** actions with a stub `RELAY_CMD` that records its arguments.
- **Model:** strong
- **Acceptance:**
  - [x] Each action calls the stub with the expected arguments including `-By`
  - [x] Invalid input (`../x`, `004;rm`) gets 400 and no call
  - [x] Every action, also a failed one, has an audit line
  - [x] `npm test` in `board/` passes

### [x] Task 6 - Page shell and overview

- **Files:** `board/index.html` (create), `board/vite.config.ts` (create),
  `board/src/web/main.tsx` (create), `board/src/web/App.tsx` (create),
  `board/src/web/Overview.tsx` (create), `board/src/web/styles.css` (create),
  `board/e2e/overview.spec.ts` (create), `board/playwright.config.ts` (create)
- **Do:** The server serves the built page. Navigation: Overview, Inbox,
  Specs, Results (tabs at the top on desktop, at the bottom on a phone). A dot
  shows whether the live connection is up; it reconnects by itself. Overview:
  a large state line ("Run on mvp: spec 051, task 4 of 12, since 07:40" or
  "Idle"), the emergency brake button (with confirmation) and its state, the
  queue with "Run now" and "Add specs", counts (tasks done, in progress,
  waiting for you), the last log lines and CI runs. Viewers see the same page
  without buttons. Light and dark colours, works at 390 px.
- **Tests at:** Playwright against the server with a stub `RELAY_CMD`, 390 and
  1366 px.
- **Acceptance:**
  - [x] The state line and queue match the stub state; after the stub changes,
        the page updates without reload
  - [x] The brake asks for confirmation, calls `stop`, and shows "stopped"
  - [x] A viewer sees no action buttons
  - [x] `npm run test:e2e` in `board/` passes at 390 and 1366 px

### [x] Task 7 - Inbox: gates and questions

- **Files:** `board/src/web/Inbox.tsx` (create), `board/e2e/inbox.spec.ts`
  (create), `board/src/web/App.tsx` (modify)
- **Do:** Everything waiting for a person, newest first: gates with the files
  that tripped them and a link to the diff ("Approve" with confirmation), open
  questions with their recommendation ("Accept recommendation" or "Answer"
  with a text field). The Inbox tab shows a count badge. After an action the
  item moves to "Done today" with who did it.
- **Tests at:** Playwright with stub state.
- **Acceptance:**
  - [x] Approving a gate calls `gate-approve` with the right spec-task
  - [x] An answer with text calls `question-answer`; "Accept" calls
        `question-accept`
  - [x] The badge count equals gates plus open questions
  - [x] `npm run test:e2e` passes at 390 and 1366 px

### [x] Task 8 - Specs: read, decide, approve

- **Files:** `board/src/web/Specs.tsx` (create), `board/src/web/SpecDetail.tsx`
  (create), `board/src/server/spec.ts` (create: `GET /api/spec/<NNN>` returns
  the spec text from the main branch), `board/e2e/specs.spec.ts` (create)
- **Do:** List with filter by group (in progress, approved, draft, done) and
  search by title. Detail: the spec rendered from Markdown with raw HTML
  disabled (`markdown-it` with `html: false`, a new dependency named here),
  tasks with their progress, open questions each with its recommendation and
  "Decided" state. For a draft: a decision box prefilled with "All open
  questions with their recommendation", editable, and "Approve spec" (calls
  `spec-approve`). The status line updates live after the commit.
- **Tests at:** Playwright with stub state and a fixture spec; Vitest for the
  Markdown rendering (a `<script>` in the spec text appears as text).
- **Acceptance:**
  - [x] Approve sends the decision text and spec number
  - [x] A spec containing `<script>` shows it as text
  - [x] Filter and search narrow the list
  - [x] `npm test` and `npm run test:e2e` pass

### [x] Task 9 - Results: diffs and test guide

- **Files:** `board/src/web/Results.tsx` (create), `board/src/web/Diff.tsx`
  (create), `board/src/server/diff.ts` (create), `board/src/server/checks.ts`
  (create), `board/e2e/results.spec.ts` (create)
- **Do:** Per finished spec on the integration branch: its tasks with commit,
  rounds and minutes (from the run record), a link to each task's diff, the
  "Try it" checklist from the `(manual)` items with check boxes for
  maintainers (stored in `.relay/board/checks.json` with person and time), and
  the pull request link. `GET /api/diff/<sha>` returns `git show --stat
  --patch` for a commit, but only for commits that `relay state` lists for the
  integration branch (no arbitrary refs), and at most 1 MB. The diff view shows
  files collapsible, added and removed lines coloured, own small renderer (no
  library).
- **Tests at:** Vitest for the sha check and size limit; Playwright with stub
  state and a fixture diff.
- **Acceptance:**
  - [x] A sha not in the state gets 404; a valid one shows its files
  - [x] Ticking a manual check persists across reload and shows who ticked it
  - [x] `npm test` and `npm run test:e2e` pass

### [x] Task 10 - Container, Compose and CI

- **Files:** `board/Dockerfile` (create), `server/compose.yaml` (create or
  modify after spec 004 Task 6), `server/.env.example` (modify),
  `.github/workflows/smoke.yml` (modify: new job `board`)
- **Do:** Multi-stage image: build the page, then Node 24 slim with
  PowerShell, git and the built board, running as a non-root user. Compose
  service `board` with `profiles: [board]`, the repository volume shared with
  the runner, `ports: "${RELAY_BOARD_BIND:-127.0.0.1}:${RELAY_BOARD_PORT:-8080}:8080"`,
  all `RELAY_BOARD_*` variables from `.env`, a health check on `/health`. The
  CI job runs lint, typecheck, unit tests, build and the Playwright tests of
  `board/` on Linux.
- **Tests at:** the CI job; `docker compose config` where Docker is available.
- **Acceptance:**
  - [ ] The `board` CI job passes
  - [ ] (manual) `COMPOSE_PROFILES=board docker compose up -d` with password
        users: login works, the overview shows the repository, `ss -ltn` shows
        the port only on the bind address
  - [ ] (manual) Behind oauth2-proxy with a trusted address: the person from
        the header is shown, a viewer sees no buttons

### [x] Task 11 - Docs

- **Files:** `README.md` (modify), `docs/BOARD.md` (create),
  `docs/AUTOPILOT.md` (modify)
- **Do:** `docs/BOARD.md`: what the board shows and does, roles, every
  `RELAY_BOARD_*` variable with its default, setups for one person (password,
  local), a server (Caddy with HTTPS in front) and a company (internal address,
  oauth2-proxy with the company login, maintainers list), the audit log, and
  what stays a human decision. README and AUTOPILOT link to it.
- **Tests at:** none (docs).
- **Acceptance:**
  - [x] Every `RELAY_BOARD_*` variable is in `docs/BOARD.md` with its default
  - [x] `pwsh -File tests/smoke.ps1` passes

## Open questions

- **Decided (2026-12-09):** all with their recommendation.
- **Build order?** Recommendation: spec 004 Tasks 1 to 6 first (the board's
  actions need queue, gates, stop and the run record), then this spec, then
  spec 004 Task 8 (docs). Spec 004 Task 7 is dropped in favour of Task 10 here.
- **Who is a maintainer by default?** Recommendation: nobody; the server warns
  at start when `RELAY_BOARD_MAINTAINERS` is empty and everyone is a viewer.
- **Live updates by polling `relay state`?** Recommendation: yes, every 10 s
  plus a file watch; a relay call takes about 2 s on a repository with 40
  specs. A long-running relay process with its own API is a later step if it
  gets slow.
- **Store manual checks in git?** Recommendation: no, in `.relay/board/` on the
  server; the pull request section shows them when the next summary is
  written (later).
- **New dependencies:** `hono`, `@hono/node-server`, `react`, `react-dom`,
  `vite`, `@vitejs/plugin-react`, `typescript`, `vitest`, `@playwright/test`,
  `bcryptjs`, `markdown-it`, plus lint and types. Recommendation: accept; no
  UI kit, no state library.

## Implementation notes

<!-- The build agent appends one line per finished task. -->
- Task 1: `Get-RelayState` (with `Get-SpecDetail`, `ConvertFrom-QuestionLines`) collects everything; `relay state -Json` writes one compressed JSON object to stdout, `relay dashboard` renders from it. Extra fields: `logBranch`, `logDir`, `files` (dashboard.files); `questions` lists all QUESTIONS.md lines with their answers (the board decides what is open); wrapped acceptance items are joined; a damaged file in `.relay/` becomes a note. Fields in `board/STATE.md`.
- Task 2: `relay answer 004-t2 "text"` (branch: -Branch, else the newest unfinished queue job of the spec, else autopilot.branch) saves the answer and writes it under its question on the branch under the branch lock, or leaves it to the run that holds the lock; `relay spec-approve` sets status and Decided bullet, commits on main as the person, pushes, and undoes the commit when the push fails. Every name (-By or git) is checked in `Get-RelayActor`: one plain line, no quotes or backticks, '<' '>' only as 'Name <mail>'. Values that start with '-' need the colon form (-Decision:-x).
- Task 3: Hono app with security headers (CSP without inline code), Origin check on every non-GET request (the login too), signed HttpOnly SameSite=Strict session cookie (Secure over HTTPS), failed logins counted before the bcrypt check (10 per address and name in 15 minutes, then 429), proxy header only from `RELAY_BOARD_TRUSTED_PROXY`, role check on every non-GET request. Node 24 runs the server from TypeScript directly (type stripping), so there is no server build. Extra variable `RELAY_BOARD_ORIGIN` (public address for the Origin check). Outside the file list: `board/eslint.config.js`, `board/.gitignore`, `board/package-lock.json`.
- Task 4: `StateService` runs `state -Json` every RELAY_BOARD_REFRESH seconds, on `refresh()` (a call during a read makes it read once more) and on changes of relay's state files in `.relay/` (allowlist: STOP, queue, gates, approvals, answers, locks; logs are left out) or under `.git/refs/`, debounced 1 s; relay's `generated` field does not count as a change; error notes mask credentials in URLs. SSE sends the newest state per client (no unbounded queue) and a ping every 25 s. Outside the file list: `src/server/relay.ts` (RelayRunner, shared with the actions: short calls one at a time, no shell; the long `queue run` of task 5 runs beside them on purpose, it holds relay's own lock) and `src/server/main.ts` (wiring).
- Task 5: `POST /api/actions/<name>` with JSON input (queue-add {specs, branch}, gate-approve/question-accept {specTask}, question-answer {specTask, text}, spec-approve {spec, decision}); checked as in the spec plus no control characters, passed as an argument list in the `-Name:value` form (a value starting with '-' stays a value) with `-By:<logged-in person>`; every action, also a refused or failed one, gets a line in `.relay/board/audit.jsonl` (time, person, action, arguments, result); run-now starts `queue run` in the background and is refused (409) while a run holds a lock. Outside the file list: `src/server/main.ts` (wiring) and `src/server/relay.ts` (a spawn that throws at once now ends as exit code 127).
- Task 6: React page built by Vite into `board/dist/web`, served by the board only after login (index.html for every page path, files under /assets); four tabs (top on a desktop, bottom under 700 px), live dot with EventSource that also reopens after an error answer (backoff 2 to 30 s; this path has no automated test), overview with state line, brake with confirmation, queue (Run now, Add specs), counts, log lines, CI and pull request. The page has no inline scripts or styles (CSP). Referrer-Policy is now `same-origin`: with `no-referrer` browsers send `Origin: null` on form posts and the board refused its own login form. Outside the file list: `src/web/{types,api,derive}.ts`, `src/web/ui.tsx`, `src/web/derive.test.ts`, `e2e/{setup,fixtures}.ts`, `src/server/{app,main}.ts` (serving the page), `src/server/testdata/relay-stub.mjs` (stop changes the stub state; `actions.test.ts` follows), `tsconfig.json`, `package.json` (scripts, React, Vite, Playwright with exact versions). `PW_CHROMIUM_PATH` points Playwright to an installed Chromium.
- Task 7: Inbox with waiting gates (files per gate, approve after a confirmation) and open questions, one item per key as relay asks them (accept the recommendation or answer in a text field); a key counts as answered once any of its lines has an answer or relay built it after `notify.answerHours` (documented in board/STATE.md); the Inbox tab shows the count; "Done today" lists approved gates and today's answers with the person. Deviation: no diff link for a gate, because a gated task is not committed and the diff endpoint serves only commits; the Inbox names the kept worktree instead (docs/autopilot/QUESTIONS.md). Outside the file list: `src/web/derive.ts`, `styles.css`, the stub (approve and answer change its state), `board/STATE.md`.
- Task 8: Specs list with group filter and title search; spec view with live status, tasks and acceptance items, open questions with recommendation and decided state, the full text rendered by markdown-it with `html: false` (new dependency as named, plus @types/markdown-it), and for drafts the decision box (prefilled, editable) with "Approve spec" after a confirmation. `GET /api/spec/<NNN>` reads the spec named in the state from `origin/<main>` (else `<main>`) with git show, no shell, at most 1 MB. markdown-it's table alignment is a style attribute that the CSP drops. Outside the file list: `src/web/markdown.ts`, tests, `src/server/app.ts`, `src/web/App.tsx` (route), `styles.css`, e2e setup and fixtures (a git repository with the fixture specs), the stub (spec-approve changes its state), package files.
- Task 9: Results per spec with finished tasks (finished specs first): commit, rounds, minutes and cost from the run record, a link to the diff, the "Try it" checklist of the (manual) items stored in `.relay/board/checks.json` with person and time (maintainers tick, everyone sees), the pull request link. `GET /api/diff/<sha>` serves only commits whose full id relay state lists, with `git show --stat --patch --no-ext-diff --no-textconv`, cut at 1 MB, killed after 20 s; the diff view renders a file's lines only while it is open. Limits: relay state lists the last 30 commits, older tasks have no diff link; ticks are keyed by the item's place in its task. Outside the file list: `src/server/app.ts`, `src/web/App.tsx`, `styles.css`, e2e setup and fixtures, tests.
- Task 10: `board/Dockerfile` (build stage, then Node 24 slim with PowerShell, git and the GitHub CLI for git fetch credentials from GH_TOKEN, user uid 10001 like the runner, health check on /health); `server/compose.yaml` with service `board` in profile `board`, ports `${RELAY_BOARD_BIND:-127.0.0.1}:${RELAY_BOARD_PORT:-8080}:8080`, settings from `server/.env` and secrets from a board-only file (`/etc/relay/board.env`, not the runner's file with agent keys), no capabilities; `server/.env.example` is created (spec 004 task 7 that would have made it was not built); CI job `board` runs lint, typecheck, unit tests, build, Playwright, `docker compose config` and `docker build`. Docker has no daemon here: building and running the image stay manual. Outside the file list: `board/.dockerignore`, root `.gitignore` (server/.env).
- Task 11: `docs/BOARD.md` with what the board shows and does, roles, every `RELAY_BOARD_*` variable with its default (plus RELAY_REPO, RELAY_CMD and the Compose-only RELAY_BOARD_ENV_FILE and RELAY_WORK_DIR), start commands with the stub and with a real repository, setups for one person, a server behind Caddy (RELAY_BOARD_ORIGIN and RELAY_BOARD_TRUSTED_PROXY are needed there) and a company with oauth2-proxy, the audit log, the human decisions and the limits; README and AUTOPILOT link to it.
