# Autopilot: unattended runs (experimental)

`relay run` stops after every task and waits for you: ship, feedback or quit.
Autopilot runs the same loop without you. A Claude Code session acts as the
orchestrator, builds approved tasks one after another on an integration
branch, and you review the whole result in one pull request.

This page describes how it was done by hand in a real project: a TypeScript
web app, about 90 tasks in one evening and two night runs (December 2026). There is no
`relay autopilot` command yet; see issue #1 and the roadmap in
[DESIGN.md](DESIGN.md). Smaller follow-ups are collected in issue #2.

## When to use it

- You have several approved specs and want them built overnight or while you
  are away.
- The checks (format, lint, unit tests, and e2e for UI work) are good enough
  that a green run means something.
- You accept reviewing a larger diff at the end instead of one per task.

Do not use it for a spec you have not read, or for work that touches `main`,
production data or secrets.

## Where the human checkpoints move

| relay run                     | Autopilot                                              |
|-------------------------------|--------------------------------------------------------|
| You approve each spec         | Same, plus a plan with order, models and rules         |
| You read each diff and ship   | The review agent checks each diff; the orchestrator ships to the integration branch |
| Each task merges into `main`  | Tasks fast-forward an integration branch (e.g. `mvp`); one draft PR to `main` |
| You answer open questions     | The orchestrator picks the smallest reversible reading and logs it |

The principle stays: every diff passes a human before `main`. Agents still
never commit; a helper script does the git work.

## Files

All in the target repository, committed:

- `docs/autopilot/PLAN.md`: what to build in which order, which model per
  task, the rules below, and how to start. Your approval lives here, with date
  and the exact scope ("specs 010 and 002 on branch mvp, never main").
- `docs/autopilot/LOG.md`: one table row per finished task: time, task id,
  checks run, anything unusual. Later runs use it to see where to continue.
- `docs/autopilot/QUESTIONS.md`: every interpretation the orchestrator chose,
  every deviation from a spec, every manual check it could not do.
- A draft pull request from the integration branch to `main`, updated after
  each spec: what is done, how to run it locally, open questions.

## The loop per task

Task ids are `<spec>-t<N>`, e.g. `004-t3`. A small helper script mirrors
`relay.ps1` (worktree per task, checks, commit). In a Linux cloud session
without PowerShell it was a Bash script with four commands:

```bash
#!/usr/bin/env bash
# Autopilot helper: one worktree per task on top of the integration branch.
set -euo pipefail
MAIN=$(cd "$(dirname "$0")/.." && pwd); WT=$(dirname "$MAIN")/wt; BASE=${BASE:-mvp}
cmd=$1; id=$2
case "$cmd" in
  start)  git -C "$MAIN" worktree add -q "$WT/$id" -b "task/$id" "$BASE" ;;
  check)  cd "$WT/$id"; npm run format:check; npm run lint; npm test
          if [ "${3:-}" = ui ]; then npm run build; npm run test:e2e; fi ;;
  stage)  # rebase first, so the review diff shows only this task
          cd "$WT/$id"; git add -A; git stash -q; git rebase -q "$BASE"; git stash pop -q
          git add -A; git diff --cached --stat "$BASE" ;;
  finish) msg=$3; note=$4; cd "$WT/$id"
          printf '| %s | %s | %s |\n' "$(date '+%d.%m. %H:%M')" "$id" "$note" >> docs/autopilot/LOG.md
          npx prettier --write docs/autopilot/LOG.md >/dev/null   # or the repo's formatter
          git add -A; git commit -q -m "$msg"; git rebase -q "$BASE"
          cd "$MAIN"; git checkout -q "$BASE"; git merge -q --ff-only "task/$id"
          git push -q origin "$BASE"; git worktree remove "$WT/$id"; git branch -q -d "task/$id" ;;
esac
```

The orchestrator then does, for each task:

1. `start <id>`
2. Start the `build` agent with the spec path, the task number and the
   absolute worktree path. Pick the model from the plan.
3. `check <id> [ui]`. On failure, send the output back to the same build
   agent.
4. `stage <id>`, then start the `review` agent with spec, task and
   `git diff --cached <base>`.
5. Send the review's feedback to the same build agent, at most two rounds.
   After that the orchestrator decides: ship, or log the task in
   `QUESTIONS.md` and stop.
6. `finish <id> "<commit message>" "<checks> | <notes>"`

## Rules for the orchestrator

Put these in `PLAN.md`. They replace the questions a human would answer.

- Never push or merge to `main`, never force-push.
- An open question in a spec counts as decided with the spec's recommendation.
- A spec that is unclear or contradicts the code: choose the smallest reading
  that is easy to change later, and log it. Skip a task only if no later task
  depends on it; otherwise stop and document the state.
- A file outside the task's **Files** list may change only if the acceptance
  criteria cannot be met otherwise, with the smallest change, a test, and a
  line in `QUESTIONS.md`. (The interactive rule "stop and explain" does not
  work when nobody is there.)
- Tell the build agent in its prompt that the run is unattended. The build
  agent template then applies both rules above instead of stopping.
- A check that still fails after two rounds: do not ship, log it, stop.
- No new dependencies except those a spec names.
- `(manual)` acceptance items stay open and go to `QUESTIONS.md`.

## Starting runs without you

Each run is a scheduled Claude Code task (or a cron job calling `claude -p`)
with a self-contained prompt: which repository, which branch, which specs,
your approval with date, "ask nothing, decide by the plan and document", and
a summary at the end. Use a permission mode that does not stop for approval,
and a push notification when the run ends.

Runs can be chained. Run 2 waits until `LOG.md` on the integration branch
contains the last task of run 1 (e.g. `013-t10`), or until 30 minutes pass
without a new commit; it checks every 15 minutes.

## Lessons from the first runs

- **Branch names.** A task branch `mvp/001-t1` cannot exist next to a branch
  `mvp` in git. Use `task/<id>`.
- **Rebase before review.** When the integration branch moved, the review
  diff showed other tasks' changes until `stage` rebased first.
- **Do not push to the integration branch while a run is active.** The run's
  fast-forward fails. Put new specs on a side branch (`specs/run5`) and let
  the next run copy them over.
- **Permission prompts block everything.** A research agent waited all night
  for a web-fetch approval. Do research before you leave, or allow the tools
  in advance.
- **Specs written ahead go stale.** A spec built after three other specs
  needs a line like "Read each file first; if it differs from this
  description, make the smallest fitting change and note it."
- **Format the log.** Appending a table row broke the format check until the
  helper ran the formatter.
- **Template leftovers.** Research agents copied template hints into specs;
  `relay check` should flag them.
- **Cancelled CI jobs look like failures.** With `cancel-in-progress`, quick
  successive commits cancel older runs. Only the newest commit counts.
- **Models per task.** Hard tasks (data model, sync, migrations) went to a
  strong model, the rest to a cheaper one; the plan named them per task.
