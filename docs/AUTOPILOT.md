# Autopilot: unattended runs (experimental)

`relay run` stops after every task and waits for you: ship, feedback or quit.
`relay autopilot` runs the same loop without you. It builds the open tasks of
approved specs one after another on an integration branch, and you review the
whole result in one draft pull request to `main`.

```powershell
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp -DryRun   # what would run
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp
```

The command grew out of manual runs in a real project (a TypeScript web app,
about 90 tasks in one evening and two night runs, December 2026); the lessons
are at the end of this page.

## When to use it

- You have approved specs and want them built overnight or while you are away.
- The checks (format check, lint, tests) are good enough that a green run
  means something.
- You accept reviewing a larger diff at the end instead of one per task.

Do not use it for a spec you have not read. It never touches `main`.

## What it does

1. Checks every spec (`relay check`) and refuses specs that are not approved.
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
   - commit, fast-forward and push of the integration branch, worktree removed.
4. Writes `docs/autopilot/LOG.md` (one line per task) and
   `docs/autopilot/QUESTIONS.md` (open manual checks, listed files that were
   not changed, stopped tasks) on the integration branch.
5. Creates or updates a draft pull request integration branch -> `main`
   (without a logged-in GitHub CLI it prints the compare link).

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
  "maxTurns": 200
}
```

`-Branch` overrides `branch`. `maxTurns` limits Claude Code sessions.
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
