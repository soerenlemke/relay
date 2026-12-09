# 003 - relay dashboard

**Status:** done (2026-12-09; approved 2026-12-09, by the maintainer by voice: "build the dashboard so we can test it in production")
**Research note:** docs/research/002-autopilot-lessons.md (same runs; no separate note)

## Goal

`relay dashboard` writes one self-contained HTML page with the state of a
repository: which autopilot run is active, how far every spec is, the latest
log lines and open questions of the integration branch, recent commits and CI
runs. It needs no service: on a laptop you open the file, on a server a timer
writes it every few minutes into a folder that a web server (for example
Caddy with basic auth) serves.

## Out of scope

- A web server, login or live updates over a socket (spec 004 may add a
  service).
- Writing anything: the page only shows state; decisions stay in specs and
  pull requests.
- Costs per run (spec 004, run record).

## Context

- `scripts/relay.ps1`: `Invoke-RelayStatus` (spec progress from the working
  tree), `Read-AutopilotLock` and `Test-AutopilotLockActive` (spec 002),
  `$autopilot` (branch, logDir), `Invoke-Quiet`, `Get-Command gh`.
- Rules from `CONTRIBUTING.md`: Windows PowerShell 5.1, ASCII only in `.ps1`,
  files written as UTF-8 without BOM, wrap native commands.
- Spec progress counts on the integration branch (the autopilot ticks tasks
  there), so the page reads specs from `origin/<branch>` when it exists and
  falls back to `origin/<main>` and the working tree.

## Tasks

### [x] Task 1 - `relay dashboard` writes the page

- **Files:** `scripts/relay.ps1` (modify), `presets/*.json` (modify),
  `tests/smoke.ps1` (modify)
- **Do:** New command `dashboard` with `-Out <path>` (default
  `.relay/dashboard.html`) and `-Branch` (default `dashboard.branch`, else
  `autopilot.branch`). It fetches `origin` (a failed fetch is shown on the page,
  not an error) and collects: specs from `docs/specs/` on the branch, on main
  and in the working tree (branch wins), each with number, title, status,
  ticked/total tasks and the next open task; active autopilot locks; the last
  `dashboard.lines` (default 15) entries of `LOG.md` and of `QUESTIONS.md` in
  the log folder on the branch; the same number of last non-empty lines of each
  file in `dashboard.files` (paths on the branch, default none); the last 10
  commits of the branch; with a usable `gh`, the last 5 CI runs of the branch.
  The page: summary counts at the top, then running locks, specs grouped as
  "in progress", "approved, not started", "draft", "done" (done collapsed),
  then log, questions, extra files, commits, CI. Inline CSS with light and
  dark colours and a layout that works at 390 px. Every text from the
  repository is HTML-encoded. `dashboard.refreshSeconds` (default 0) adds a
  meta refresh. Presets get a `dashboard` block with the defaults.
- **Tests at:** the written HTML file in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] After the autopilot block of the smoke test, `relay dashboard -Out
        <file>` writes a file that names spec 004 as done (2/2) and a spec with
        open tasks with its next task
  - [x] The page shows a log line of the autopilot branch and an open question
  - [x] A spec title with `<script>` appears encoded (`&lt;script&gt;`), never
        as a tag
  - [x] Without a usable `gh` the page says that CI runs are not available
  - [x] `pwsh -File tests/smoke.ps1` passes
  - [ ] (manual) Run it in a real repository and open the file on a phone and
        on a desktop

### [x] Task 2 - Docs

- **Files:** `README.md` (modify), `docs/AUTOPILOT.md` (modify)
- **Do:** `README.md`: the command in "Usage" and the `dashboard` config keys.
  `docs/AUTOPILOT.md`: a section "Dashboard" with a cron line that writes the
  page every five minutes and a Caddy site block with `basic_auth` that serves
  the folder.
- **Tests at:** none (docs).
- **Acceptance:**
  - [x] Every new config key is in `README.md` with its default
  - [x] `pwsh -File tests/smoke.ps1` passes

## Open questions

- **Decided (2026-12-09):** all with their recommendation.
- **Static page or small service?** Recommendation: static page now; spec 004
  can serve it from the relay service later.

## Implementation notes

<!-- The build agent appends one line per finished task. -->
- Task 1: specs are read from the working tree, then `origin/<main>`, then `origin/<branch>` (last wins). The page title is the repository name from `origin`, not the folder, because worktrees have other names. Status `superseded`, `dropped` or `obsolete` counts as done. Manual check done once against the reiseplaner repository (41 specs, branch `mvp`, `dashboard.files` with its own log and questions files) at 390 and 1366 px.
- Task 2: README usage and config keys; `docs/AUTOPILOT.md` section "Dashboard" with a cron line and a Caddy block with `basic_auth`.
