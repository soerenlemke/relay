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
