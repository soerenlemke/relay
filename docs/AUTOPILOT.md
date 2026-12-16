# Autopilot: unattended runs (experimental)

`relay run` stops after every task and waits for you: ship, feedback or quit.
`relay autopilot` runs the same loop without you. It builds the open tasks of
approved specs one after another on an integration branch, and you review the
whole result in one draft pull request to `main`.

```powershell
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp -DryRun   # what would run
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp
.\scripts\relay.ps1 autopilot 009 -Branch mvp -Wait   # starts when the run above is done
```

The command grew out of manual runs in a real project (a TypeScript web app,
about 150 tasks over five days and nights, December 2026); the lessons are at
the end of this page.

## When to use it

- You have approved specs and want them built overnight or while you are away.
- The checks (format check, lint, tests) are good enough that a green run
  means something.
- You accept reviewing a larger diff at the end instead of one per task.

Do not use it for a spec you have not read. It never touches `main`.

## What it does

1. Checks every spec (`relay check`) and refuses specs that are not approved.
   Takes a lock for the integration branch (`.relay/autopilot-<branch>.lock`)
   and stops when another run holds it; with `-Wait` it waits until the other
   run is done (see [Running it without you](#running-it-without-you)).
2. Checks out the integration branch in a worktree next to the repository
   (`../<repo>-<branch>`), creates it from `main` if needed and merges the
   latest `main` into it. A merge conflict stops the run.
3. For each open task, in the given spec order:
   - a worktree `../<repo>-<spec>-t<N>` on `task/<spec>-t<N>` from the
     integration branch,
   - the build agent, non-interactive, told that nobody can answer,
   - relay runs `commands.formatCheck`, `lint` and `test` itself; a failure
     goes back to a new build session as `.relay/feedback.md`,
   - the review agent, non-interactive, ending with `Verdict: ship` or
     `Verdict: changes` plus "Feedback for the build agent",
   - up to `autopilot.maxRounds` feedback rounds, then
   - commit and fast-forward of the integration branch, worktree removed.
   The branch is pushed after every spec (or every task, or once at the end,
   see `push` below), and always before the run stops.
4. Writes `docs/autopilot/LOG.md` (one line per task) and
   `docs/autopilot/QUESTIONS.md` (open manual checks, listed files that were
   not changed, stopped tasks) on the integration branch.
5. Creates or updates a draft pull request integration branch -> `main`
   (without a logged-in GitHub CLI it prints the compare link). The body has
   a summary (log and questions) and one section per finished spec: its tasks,
   "Try it" with the spec's `(manual)` checks, and "Left for you" with its
   questions. The sections sit between `<!-- relay:... -->` markers; text you
   add around them stays. The same text is in `PULL_REQUEST.md` in the log
   folder on the branch.

A task that is still not good after the last round, or a review without a
verdict twice, stops the whole run with exit code 1. Its worktree stays, and
the reason is in `QUESTIONS.md`. Run the command again after fixing it: it
continues with the first unticked task on the integration branch.

## Configuration

```json
"autopilot": {
  "branch": "autopilot",
  "maxRounds": 2,
  "logDir": "docs/autopilot",
  "maxTurns": 200,
  "push": "spec",
  "staleLockHours": 24
}
```

`-Branch` overrides `branch`. `maxTurns` limits Claude Code sessions.
`push`: `spec` (default) pushes after the last task of each spec, `task` after
every task, `end` once when the run ends. Each push to a branch with an open
pull request starts your CI, see [CI minutes](#ci-minutes).
`staleLockHours`: a lock from another machine older than this is replaced.
Check commands are split on spaces; use a script for anything with quotes or
pipes.

## Permissions

Nobody answers a permission prompt in an unattended run, so a prompt stalls
the run. Allow everything the agents need up front: the shell commands in
`shellAllow` (written into `.claude/settings.json` and the Copilot
`--allow-tool` list). Copilot calls get `--no-ask-user`. Research needs web
access; do it before you leave.

## Running it without you

Use any scheduler that can start PowerShell in the repository:

```powershell
# Windows Task Scheduler, action:
powershell -NoProfile -File C:\dev\my-repo\scripts\relay.ps1 autopilot 004,007 -Branch mvp
```

```bash
# cron, PowerShell 7 on Linux:
30 23 * * * cd /srv/my-repo && pwsh -NoProfile -File scripts/relay.ps1 autopilot 004,007 -Branch mvp >> .relay/autopilot.log 2>&1
```

A Claude Code scheduled task can call the same command. Do not push to the
integration branch yourself while a run is active.

To queue runs, give each scheduler entry `-Wait`: a run that finds the lock of
another run on the same branch checks again every minute and starts when it is
gone. Without `-Wait` it stops with exit code 1. A lock whose process no
longer runs is replaced with a warning. Do not rely on "no commit for a while"
to decide that a run is finished: a long task can be silent for an hour.

## Dashboard

`relay dashboard` writes one HTML page with the state of the repository:
active runs (locks), every spec with its progress and next task, the last
lines of `LOG.md` and `QUESTIONS.md` on the integration branch, extra files
from `dashboard.files`, the last commits and, with a logged-in GitHub CLI, the
last CI runs. It is a static file without scripts; it works on a phone.

```powershell
.\scripts\relay.ps1 dashboard -Out .relay/dashboard.html   # open it in a browser
```

On a server, let a timer write it into a folder that the web server serves,
and protect that folder with a password (the page shows spec titles, log lines
and questions):

```bash
# cron: every five minutes
*/5 * * * * cd /srv/my-repo && pwsh -NoProfile -File scripts/relay.ps1 dashboard -Out /var/www/relay/index.html >/dev/null 2>&1
```

```caddyfile
relay.example.org {
	basic_auth {
		# caddy hash-password --plaintext '...'
		soeren $2a$14$...
	}
	root * /var/www/relay
	file_server
}
```

Set `"dashboard": { "refreshSeconds": 300 }` so an open page reloads itself.

For a live page with buttons (approve gates, answer questions, queue specs,
emergency brake) and logins for a team, use the relay board instead:
[BOARD.md](BOARD.md).

## Server mode

relay can run on a server without a chat session or a person at the
keyboard: a timer works off a queue of runs, risky changes stop at a gate,
questions reach you on your phone, every run has limits and an emergency
stop, and every task leaves a record. The setup of a server (container,
systemd timer, secrets) is in [server/README.md](../server/README.md); the
live board for a team is in [BOARD.md](BOARD.md).

Ticket intake ([INTAKE.md](INTAKE.md)) has its own timer. Intake and
`queue run` never work at the same time on one machine: they share the
agent's usage limit and the main folder. Each starts nothing while the other
holds its lock, and the branch name `intake` is reserved for intake's lock.

### What stays with a person

- **Approve the spec**: only approved specs are built (`**Status:**
  approved` on `main`, or `relay spec-approve` / the board).
- **Open gates**: a task whose diff touches a gated path waits until a
  person approves it. Gates never open by themselves.
- **Answer questions**, or let the recommendation stand: an undecided open
  question of a spec is asked first and built with its recommendation after
  `notify.answerHours`.
- **Merge to `main`**: relay never does; the run ends with a draft pull
  request.
- **Stop**: the emergency stop (`relay stop`, `/relay stop`, the board's
  brake) ends a run before its next task.

### Queue

```powershell
.\scripts\relay.ps1 queue add '004,007' -Branch mvp   # one job, waits in .relay/queue.json
.\scripts\relay.ps1 queue                            # list: id, state, branch, specs
.\scripts\relay.ps1 queue run                        # runs the oldest open job, one per call
.\scripts\relay.ps1 queue remove 3                   # drops a waiting job
```

A timer calls `queue run` every few minutes. Each call runs at most one job
(an autopilot run with its lock) and sets its state: `waiting`, `running`,
`done`, `stopped` (the reason is kept) or `gate`. While a run holds a lock, or
a job's process is still alive, `queue run` starts nothing. A job at a gate,
or one that waits for answers, blocks the queue: later jobs could build on
code that still changes. Quote the spec list in PowerShell (`'004,007'`),
otherwise it becomes two numbers. A `stopped` job is not run again: fix the
cause, then `queue add` the specs once more (the run goes on with the first
unticked task). `queue list` is the same as `queue`.

### Gates

```json
"gates": [
  { "name": "dependencies", "paths": ["package.json", "package-lock.json"] },
  { "name": "ci", "paths": [".github/workflows/**"] }
]
```

Paths are globs as in `.gitignore`: `*` and `?` stay in one folder, `**`
crosses folders, a pattern without `/` matches the file name in any folder,
and a trailing `/` means the whole folder. Renames count with both names.
After the review says ship and before the commit, the task's changed files
are compared with the gates. A hit:

- keeps the worktree, writes `- 004-t2: gate <name> (<files>): waiting for
  approval` to `QUESTIONS.md` and pushes it,
- sets the job to `gate` and ends the run with exit code 3 (not 1).

`relay approve 004-t2` (or `/relay approve 004-t2` in the job's issue, or the
board) records the approval in `.relay/approvals.json`. The next run commits
that task without building it again, then goes on. An approval belongs to
the gate it was given for; a new gate on the same task needs a new one.
Presets ship default gates: dependency manifests and lock files, CI
workflows, migrations, and paths with `auth`, `security` or `crypto`.
Without `gates` in the config nothing is gated.

### Question channel

With a logged-in GitHub CLI, every queue job gets one issue "relay: <branch>
<specs>" (label `relay`). Stops, gates and new open questions are posted
there as comments, and the issue is closed when the job is done. Before each
task relay reads new comments by the repository owner (or `notify.maintainers`)
and acts on lines like:

- `/relay approve 004-t2`: opens a gate,
- `/relay answer 004-t2 <text>`: adds the answer to `QUESTIONS.md` and to the
  build of that spec,
- `/relay stop`: sets the stop switch.

Comments by other people, and relay's own comments, are never read as
commands. `notify.command` gets every message on standard input, for example
a push message with ntfy: `"command": "curl -s -d @- https://ntfy.sh/<long
random topic>"`. relay splits it at spaces (quotes are not supported; put
anything longer into a script), runs it without a shell and never stores credentials;
on Windows PowerShell 5.1 write `curl.exe`, since `curl` is an alias there.
For a repository owned by an organisation, list the people in
`notify.maintainers` (the owner is then the organisation).

Without `gh`, everything works through `relay approve`, `relay answer` and
`QUESTIONS.md`.

Open questions: in a run with a channel (an issue or a notify command), an
open question of the spec without a decided marker is asked once before the
spec's first task. The run then ends with exit code 0 and the job waits until
an answer for the spec arrives (any answer ends the wait) or
`notify.answerHours` have passed; then the recommendation is built and
`QUESTIONS.md` says so. A gate never opens this way. Without a channel,
nothing waits, as before.

### Budgets and the stop switch

```json
"budget": { "maxTasks": 30, "maxMinutes": 600, "maxPushes": 20, "maxCostUsd": 0 }
```

Checked before each task; 0 (or a missing key) means no limit. When one is
reached the run stops cleanly: the reason goes to `QUESTIONS.md`, the summary
is written, the branch is pushed (this last push may go past `maxPushes`, so
no finished work stays local) and the run ends with exit code 4; a queue job
becomes `stopped`. `maxCostUsd` counts only what the agent reports (Claude
Code's JSON output); no estimates.

`relay stop` writes `.relay/STOP`: a run stops before its next task (exit
code 4) and `queue run` does nothing until `relay stop -Clear`. A queue job
stopped by the switch stays `waiting` and goes on after `-Clear`.

### Run record

Every task appends one JSON line to `runs.jsonl` in `autopilot.logDir`
(default `docs/autopilot`) on the integration branch: run id, branch, spec,
task, start, end, minutes, builds, feedback rounds, models, gates hit, result
(`shipped`, `stopped`, `gate`), reason and, where
the agent reports them, cost and tokens. `relay dashboard` and the board
show the last runs with their sums.

### Lessons

Every time a check fails or the review asks for changes, the build agent made
a mistake that the setup did not prevent. relay keeps these rounds and turns
them into proposals, so the same mistake costs a round only once.

- **What is kept:** each feedback round appends one JSON line to
  `feedback.jsonl` in `autopilot.logDir`: run, branch, spec, task, round,
  kind (`check` or `review`), the check command and the feedback text.
- **`relay lessons -Branch <branch> [-Run <id>]`:** writes the section of one
  run (default: the newest) into `LESSONS.md` in the same folder: the numbers
  (tasks, feedback rounds, the check that failed most often, stopped tasks)
  and up to `maxLessons` proposals from the review role. Each proposal names
  where it was seen, its kind (a rule, a check, a gate, a skill, a spec habit)
  and one concrete change. A second call replaces the section of that run.
- **At the end of a run:** autopilot does the same on its own when the run
  ends (all tasks done, a task stopped, a budget reached; not at a gate and
  not with the stop switch). The draft pull request gets a block with the
  numbers and the proposals. With the cost budget used up only the numbers
  are written. A failing lessons step never fails the run: it leaves a
  warning and a `lessons: failed` line in `QUESTIONS.md`.
- **A person applies them.** relay changes no rule, check or gate by itself.
  The `agent-setup` gate below keeps a build agent from doing it either.

```json
"lessons": {
  "keepFeedback": true,
  "maxFeedbackChars": 4000,
  "auto": "onFeedback",
  "maxLessons": 7
}
```

| Key | Default | Meaning |
| --- | --- | --- |
| `keepFeedback` | `true` | Keep the feedback rounds in `feedback.jsonl` |
| `maxFeedbackChars` | `4000` | Longer feedback texts are cut |
| `auto` | `onFeedback` | Lessons at the end of a run: `onFeedback` (only when the run had a feedback round), `always`, `never` |
| `maxLessons` | `7` | The most proposals per run |

**Secrets:** the kept text is the output of your checks and the review. If a
check can print tokens or personal data, that output lands in git on the
integration branch. Set `keepFeedback` to `false` or a small
`maxFeedbackChars`, or fix the check.

The presets ship a gate for the agent setup, so a task that changes the rules
it works under waits for a person:

```json
{ "name": "agent-setup", "paths": ["AGENTS.md", ".claude/**", ".github/agents/**", ".github/copilot-instructions.md", "relay.config.json", "scripts/relay.ps1", "scripts/relay-hook.ps1"] }
```

`relay doctor` warns when a config has gates but none covers `AGENTS.md`. In
a repository whose product is these scripts (relay itself), drop the two
script paths from the gate.

### Exit codes

| Code | Meaning |
| --- | --- |
| 0 | done, or nothing to do, or waiting for answers |
| 1 | a task stopped (checks or review still failing), or an error |
| 3 | a task waits at a gate |
| 4 | a budget is reached or the stop switch is set |

### Commands for people and the board

```powershell
.\scripts\relay.ps1 approve 004-t2 -By "Ann"                       # open a waiting gate
.\scripts\relay.ps1 answer 004-t2 "Use port 9090" -By "Ann"         # answer an open question
.\scripts\relay.ps1 spec-approve 007 -Decision "All open questions with their recommendation" -By "Ann <ann@example.com>"
.\scripts\relay.ps1 stop [-Clear] [-By "Ann"]                       # emergency stop
.\scripts\relay.ps1 state -Json                                     # everything as one JSON object (board/STATE.md)
```

`spec-approve` checks the spec (`relay check` without FAIL), sets the status
line and a `Decided` bullet, commits on `main` with the person as author and
pushes; it refuses a dirty main folder or an approved spec. `-By` defaults
to `git config user.name`; names must be one plain line. A value that starts
with `-` needs the colon form, e.g. `-Decision:-x`.

## CI minutes

On a private repository every push to a branch with an open pull request runs
your whole CI. With one push per task and a 10-minute CI, a few nights use up
a month of included minutes. Ways to spend less:

- keep `push: spec` (or use `end`);
- skip CI for commits that touch only the autopilot log, and cancel older runs
  when a newer push arrives:

```yaml
on:
  pull_request:
    paths-ignore:
      - "docs/autopilot/**"
concurrency:
  group: ci-${{ github.ref }}
  cancel-in-progress: true
```

- the run checks every task itself (format check, lint, tests); one green CI
  run on the newest commit before you merge is what counts.

When the minutes or the spending limit are used up, GitHub does not start the
jobs and shows them as failed ("The job was not started because ... spending
limit"). That is no failure of the code. Raise the limit for one run, or
re-run CI on the newest commit later.

## Usage limits

If the agent provider's usage limit stops a run half way, run the same
command again when the limit has reset. It continues with the first unticked
task on the integration branch; finished tasks are already committed.

## Rules the agents follow

The build agent template has a section for unattended runs: an unclear spec
gets the smallest reading that is easy to change later; a file outside the
task's **Files** list changes only if the acceptance criteria cannot be met
otherwise, minimally and with a test. Both are explained in the spec's
implementation notes. `(manual)` acceptance items stay open and end up in
`QUESTIONS.md`.

## Lessons from the manual runs

- **Branch names.** A task branch `mvp/001-t1` cannot exist next to a branch
  `mvp` in git; autopilot uses `task/<spec>-t<N>`.
- **Rebase before review and commit.** When the integration branch moved, the
  diff showed other tasks' changes.
- **Do not push to the integration branch during a run.** The run's
  fast-forward fails. Put new specs on `main` (autopilot merges it in) or on a
  side branch.
- **Permission prompts block everything.** A research agent waited all night
  for a web-fetch approval.
- **Specs written ahead go stale.** A spec built after other specs needs a
  "State at build time" note; the research agent template asks for it.
- **Log lines, not tables.** Markdown formatters rewrite tables; list items
  survive the format check.
- **Template leftovers.** `relay check` warns about them.
- **Cancelled CI jobs look like failures.** With `cancel-in-progress`, quick
  successive commits cancel older runs. Only the newest commit counts.
- **Models per task.** Hard tasks went to a strong model; a task can say so
  with `- **Model:** strong`.
- **Two runs on one branch.** A run was started because the previous one had
  not committed for an hour; it was in the middle of a long task. Now the lock
  prevents that.
- **CI minutes run out.** A push per task used a month of minutes in three
  days. Now the default is one push per spec.
- **Decide questions in batches.** Research gives every open question a
  recommendation; the human accepts them in one line, and `relay check` no
  longer warns about decided ones.
- **Required sections.** A spec from another session lacked the project's
  privacy section; `spec.requiredSections` catches that.
- **The pull request is the test guide.** One section per spec with what to
  try saved the human from reading the specs again.
- **Network in the sandbox.** Import scripts could not reach their data
  sources while building; they were tested with fixtures and the real run
  became a manual step.
