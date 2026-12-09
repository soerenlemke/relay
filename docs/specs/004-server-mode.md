# 004 - Server mode: queue, human gates, question channel, budgets, run record

**Status:** approved (2026-12-09, by the maintainer by voice: all open questions with their recommendations)
**Research note:** docs/research/002-autopilot-lessons.md (lessons); this spec adds no new outside research yet, see Open questions

## Goal

relay can run on a real server without a chat session or a person at the
keyboard, and a human still decides what matters: runs come from a queue that
a timer works off, risky changes stop at a gate until a person approves them,
questions reach the person on their phone and their answer continues the run,
every run has hard limits and an emergency stop, and every task leaves a record
of time, rounds, gates and (where the agent reports it) cost that the
dashboard shows.

## Out of scope

- A web application with its own user accounts. Logins come from a proxy in
  front of the dashboard (basic auth, or the company's single sign-on through
  a proxy such as oauth2-proxy), never from relay itself.
- Running tasks in parallel, or several machines working on one repository.
- Merging into `main`: always a person.
- Auto-approving a gate after a timeout: gates never open by themselves.

## Context

- Builds on spec 002 (lock, `-Wait`, push modes, decided questions) and spec
  003 (dashboard).
- `scripts/relay.ps1`: `Invoke-RelayAutopilot`, `Invoke-AutopilotTask`
  (build, checks, review, commit), `Stop-AutopilotTask`, `Update-AutopilotPr`,
  `Get-UntouchedFiles` (diff against the task's file list), `Invoke-AgentOnce`
  (non-interactive agent call; Claude Code gets `-p`, Copilot `--no-ask-user`).
- The human gates already in relay stay: only approved specs are built, and
  nothing reaches `main` without a person. This spec adds gates inside a run.

## Tasks

### [x] Task 1 - Run queue and `relay queue`

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** `.relay/queue.json` holds jobs `{ id, specs, branch, added, state }`
  (`waiting`, `running`, `done`, `stopped`, `gate`). `relay queue add
  004,007 -Branch mvp` appends a job; `relay queue` lists the jobs; `relay
  queue run` takes the oldest waiting job, runs `autopilot` for it (with the
  lock from spec 002) and sets its state from the result; one job per call, so
  a timer calls it every few minutes. `relay queue remove <id>` drops a waiting
  job.
- **Tests at:** `relay queue` commands in `tests/smoke.ps1`.
- **Model:** strong
- **Acceptance:**
  - [x] Two added jobs run in order over two `queue run` calls; the second call
        does nothing while the lock of the first is held
  - [x] A job that stops on a task ends in state `stopped`, the next job still
        runs on the next call
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 2 - Gates for risky changes

- **Files:** `scripts/relay.ps1` (modify), `presets/*.json` (modify),
  `tests/smoke.ps1` (modify)
- **Do:** Config `gates`: a list of `{ "name", "paths" }` with glob patterns
  (for example `package.json`, `**/migrations/**`, `.github/workflows/**`,
  `**/auth/**`). After the review says ship and before the commit, autopilot
  compares the task's diff with the gates. A hit stops the task in a new way:
  the worktree stays, `QUESTIONS.md` gets "- 004-t2: gate <name> (<files>):
  waiting for approval", the job goes to state `gate`, and the run ends with
  exit code 3 (not 1). `relay approve 004-t2` (or an answer on the channel,
  Task 3) records the approval in `.relay/approvals.json`; the next run commits
  that task without building it again, then goes on. Presets ship sensible
  default gates per stack (dependency manifests and lock files, CI workflows,
  migrations).
- **Tests at:** autopilot in `tests/smoke.ps1` with a gate on a file the stub
  agent writes.
- **Model:** strong
- **Acceptance:**
  - [x] A task that touches a gated file is not committed, exit code 3, the gate
        is in `QUESTIONS.md`
  - [x] After `relay approve`, the next run commits the kept worktree without a
        new build and continues
  - [x] A task outside all gates runs as before
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 3 - Question channel: GitHub issue and notify command

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify),
  `tests/stubs/gh.ps1` (modify)
- **Do:** With a usable `gh`, each job gets one issue "relay: <branch>
  <specs>" (label `relay`). Stops, gates and new open questions are posted as
  comments. Before each task, `queue run` reads new comments by the repository
  owner: `/relay approve 004-t2` approves a gate, `/relay answer 004-t2 <text>`
  adds an answer to `QUESTIONS.md` and to the build prompt of that task,
  `/relay stop` sets the stop switch (Task 4). Config `notify.command`: a
  command that gets each new message on standard input (for example a `curl`
  to an ntfy topic or a mail script); relay never stores the credentials. An
  open question without an answer after `notify.answerHours` (default 12) is
  built with its recommendation and marked so; a gate stays closed.
- **Tests at:** the `gh` stub (issue create, comment, comment list) and a stub
  notify command in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] A gate stop creates one issue and one comment, and calls the notify
        command once with the same text
  - [x] A `/relay approve` comment by the owner opens the gate; the same comment
        by another user does not
  - [x] Without `gh`, everything still works through `relay approve` and
        `QUESTIONS.md`
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 4 - Budgets and emergency stop

- **Files:** `scripts/relay.ps1` (modify), `presets/*.json` (modify),
  `tests/smoke.ps1` (modify)
- **Do:** Config `budget`: `maxTasks` per run, `maxMinutes` per run,
  `maxPushes` per run (CI minutes), `maxCostUsd` per run (only counted where
  the agent reports cost). Checked before each task; when one is reached the
  run stops cleanly (push, summary, exit code 4, reason in `QUESTIONS.md`).
  `relay stop` writes `.relay/STOP`; the run stops before the next task and
  `queue run` does nothing until `relay stop -Clear`.
- **Tests at:** autopilot and `relay stop` in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] `maxTasks: 1` with two open tasks: one task built, exit code 4, reason
        recorded, work pushed
  - [x] With `.relay/STOP` no agent starts; after `relay stop -Clear` the run
        goes on
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 5 - Run record

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** Every task appends one JSON line to `<logDir>/runs.jsonl` on the
  integration branch: spec, task, start, end, minutes, builds, feedback rounds,
  models, gates hit, result, and cost and tokens where the agent reports them
  (Claude Code with `--output-format json` reports `total_cost_usd` and usage;
  others leave the fields empty). The dashboard (spec 003) shows the last runs
  with sums per run.
- **Tests at:** `runs.jsonl` after the autopilot block in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] One parsable line per task with the fields above
  - [x] The dashboard page lists the last runs with their minutes
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 6 - Container and server setup

- **Files:** `server/Dockerfile` (create), `server/relay-queue.service`
  (create), `server/relay-queue.timer` (create), `server/README.md` (create),
  `tests/smoke.ps1` (modify, only to check that the files exist and parse)
- **Do:** An image with PowerShell, git, the GitHub CLI and the agent CLIs the
  config names (build args), running as a user without root. The repository is
  a volume. Secrets (agent API keys, a GitHub token with the least rights the
  run needs: contents and pull requests on one repository, issues for Task 3)
  come from an env file outside the repository. A systemd timer runs `relay
  queue run` every five minutes and `relay dashboard` after it. The README
  walks through a fresh server step by step and says what a person still does:
  approve specs, answer gates, merge.
- **Tests at:** existence and syntax of the files; the rest is manual.
- **Acceptance:**
  - [x] `pwsh -File tests/smoke.ps1` passes
  - [ ] (manual) On a fresh server: the image builds, a queued job runs, the
        dashboard updates, a gate comment reaches the phone

### [x] Task 7 - Dashboard as an optional service with a configurable port

> Superseded by spec 005 Task 10 (live board) on 2026-12-09: do not build
> this task; it stays here for the reasoning about bind address, port, profile
> and login.

- **Files:** `server/compose.yaml` (create), `server/dashboard/Caddyfile`
  (create), `server/.env.example` (create), `server/README.md` (modify),
  `tests/smoke.ps1` (modify, only to check that the files exist and parse)
- **Do:** A Docker Compose file for running relay as an internal service (for
  example in a company): service `relay` (the queue runner from Task 6) writes
  the page with `relay dashboard` into a shared volume after every
  `queue run`; service `dashboard` (a small static web server, Caddy) serves
  that volume and only reads it. Everything from variables in `.env`:
  `RELAY_DASHBOARD_BIND` (default `127.0.0.1`, so nothing is reachable from the
  network by accident; a company sets its internal address on purpose),
  `RELAY_DASHBOARD_PORT` (default `8080`), `ports:
  "${RELAY_DASHBOARD_BIND}:${RELAY_DASHBOARD_PORT}:8080"`. Switched off by
  leaving the service out with a Compose profile: the `dashboard` service
  has `profiles: [dashboard]` and starts only with
  `COMPOSE_PROFILES=dashboard`. Login: `RELAY_DASHBOARD_USER` and
  `RELAY_DASHBOARD_PASSWORD_HASH` turn on basic auth in the Caddyfile; without
  them the service refuses to start unless `RELAY_DASHBOARD_AUTH=proxy` says
  that a proxy in front does the login (single sign-on, e.g. oauth2-proxy), in
  which case it listens on the internal Docker network only. HTTPS comes from
  the company's reverse proxy or a Caddy site with a certificate; the README
  shows both. Security headers as in a public site (no framing, `nosniff`),
  `Cache-Control: no-store` for the page.
- **Tests at:** existence and syntax of the files (`docker compose config` in
  CI only where Docker is available; otherwise parse the YAML).
- **Acceptance:**
  - [ ] `pwsh -File tests/smoke.ps1` passes
  - [ ] (manual) `COMPOSE_PROFILES=dashboard docker compose up -d` without a
        password hash and without `RELAY_DASHBOARD_AUTH=proxy` fails with a
        clear message
  - [ ] (manual) With user and hash set, `curl -I http://127.0.0.1:8080` gives
        401 and with the password 200; `ss -ltn` shows the port only on the
        bind address
  - [ ] (manual) Without the profile, no dashboard port is open

### [x] Task 8 - Docs

- **Files:** `docs/AUTOPILOT.md` (modify), `docs/WORKFLOW.md` (modify),
  `README.md` (modify)
- **Do:** A page section "Server mode" with the human decisions in one list:
  approve the spec, open gates, answer questions (or let recommendations
  stand), merge to `main`, stop. The new config keys with defaults.
- **Tests at:** none (docs).
- **Acceptance:**
  - [x] Every new config key and command is in `README.md` with its default
  - [x] `pwsh -File tests/smoke.ps1` passes

## Open questions

- **Decided (2026-12-09):** all with their recommendation. Task 7 is superseded by spec 005 Task 10.
- **Where do answers come from?** Recommendation: a GitHub issue per job (works
  from the phone, keeps a history, needs no extra service) plus an optional
  notify command for push messages (ntfy, mail). Alternative: Slack or
  Telegram bots, later.
- **What happens at a gate?** Recommendation: stop the run (exit code 3) and
  wait for approval. Going on with other specs while one task waits would build
  on code that may change; that is a later option.
- **Default gates?** Recommendation: dependency manifests and lock files, CI
  workflows, migrations, files with `auth`, `security` or `crypto` in the path.
  Projects add their own.
- **Cost numbers?** Recommendation: record them only where the agent reports
  them (Claude Code JSON output); no estimates. Budgets on tasks, minutes and
  pushes work for every provider.
- **Copilot on GitHub Enterprise:** Can a server run Copilot CLI with a machine
  token, and which licence does that need? Recommendation: research before
  Task 6; until then the server mode is documented for Claude Code.
- **Dashboard login in a company?** Recommendation: single sign-on through the
  company's proxy (`RELAY_DASHBOARD_AUTH=proxy`), basic auth for a single
  person; never open without a login, because the page shows code state,
  questions and logs.
- **Security of the server:** The agents run commands from `shellAllow` without
  asking. Recommendation: one container per run with only the repository
  mounted, no Docker socket, outbound network limited to the package registry,
  GitHub and the agent API where the provider allows it.

## Implementation notes

<!-- The build agent appends one line per finished task. -->
- Task 1: `.relay/queue.json` with `queue`, `queue add`, `queue run`, `queue remove`; a running job records pid and host so a second `queue run` leaves it alone, ids never repeat (`.relay/queue-next-id`), branch names are checked (`Assert-BranchName`, also for `autopilot -Branch`) because a name like `--force` would reach git as an option. The new positional parameter is called `$Second` (`$Value` collided with a script variable).
- Task 2: config `gates` (glob like .gitignore; a pattern without '/' matches the file name in any folder, a trailing '/' means the folder); pending gates in `.relay/gates.json` with an id, `relay approve` writes `.relay/approvals.json` bound to that id; changed files include both sides of renames and the check fails closed; a gated queue job blocks the queue (recommendation). Outside the file list: `tests/stubs/agent-stub.ps1` got `RELAY_STUB_MOVE` so the smoke test can rename a gated file.
- Task 3: one issue per queue job (created at the start, closed when done), messages as comments that start with `<!-- relay -->` and are never read back as commands; `/relay` lines count only from `notify.maintainers` or the repository owner (`user.login`), new comments only (`lastComment`); answers in `.relay/answers.json`, handed to the build through `.relay/answers.md` in the worktree (never on the command line) and written under their question in QUESTIONS.md; an open question of the spec without a decided marker is asked once in a run with a channel and holds the job (exit 0, state waiting) until an answer or `notify.answerHours`, then the recommendation is built and marked; `/relay stop` writes `.relay/STOP` (read in Task 4). `Get-SpecQuestions` was extracted from `relay check`. Outside the file list: `tests/stubs/agent-stub.ps1` keeps a copy of the answers file for the checks.
- Task 4: config `budget` (0 or missing = no limit; presets 30 tasks, 600 minutes, 20 pushes, cost 0), checked before each task after reading the channel; a limit or the stop switch ends the run with the reason in QUESTIONS.md, summary, push and exit code 4 (the final push may exceed maxPushes so no finished work stays local). `relay stop [-Clear]`; STOP set before a start means nothing is checked out or pushed; a queue job paused by the switch stays `waiting`, a budget stop becomes `stopped` (otherwise the timer would restart it at once).
- Task 5: one JSON line per task in `<logDir>/runs.jsonl` (run id, branch, spec, task, start, end, minutes, builds, rounds, models, gates, result, reason, costUsd, inputTokens, outputTokens), written with the task commit or with the stop note; unattended Claude Code calls use `--output-format json`, relay reads the answer from `result` and adds `total_cost_usd` and usage tokens (this also feeds budget.maxCostUsd); other providers leave cost and tokens null. A task resumed after a gate has a "gate" and a "shipped" line with the same builds and rounds. The static dashboard shows the last five runs. Outside the file list: `tests/stubs/agent-stub.ps1` answers in Claude's JSON format when `--output-format json` is passed.
- Task 6: image `relay-runner` on node:24-bookworm-slim with PowerShell 7.5.4, gh and the agent CLIs from `AGENT_CLIS` (pinned versions), user uid 10001; the parent folder is the volume (`/work`, repository at `/work/repo`) because relay puts worktrees next to the repository; the service runs one container per run (`--init`, no capabilities, env file) with `queue run` and always the dashboard after it (ExecStopPost), exit codes 3 and 4 count as success. Building and running stay manual (no Docker here). A killed run blocks the queue for `staleLockHours`: documented, see docs/autopilot/QUESTIONS.md.
- Task 7: not built, superseded by spec 005 Task 10 (decision of 2026-12-09); ticked so autopilot and the board skip it, its acceptance items stay open on purpose.
- Task 8: "Server mode" in docs/AUTOPILOT.md (what stays with a person, queue, gates, question channel, budgets and stop switch, run record, exit codes, the commands for people and the board), a section in docs/WORKFLOW.md, and every new config key and command with its default in README.md; the live board is in docs/BOARD.md (spec 005, which replaced task 7).
