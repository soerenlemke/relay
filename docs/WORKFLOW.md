# relay workflow

relay splits AI-assisted development into roles with human checkpoints:

| Role     | Does                                              | Model         |
|----------|---------------------------------------------------|---------------|
| research | investigates, writes `docs/specs/NNN-*.md`        | strong        |
| build    | implements ONE task in its own git worktree       | cheap / fast  |
| review   | checks the diff against the spec, drafts feedback | strong        |
| you      | approve the spec, read the diff, decide to ship   | -             |

Which tool and model runs each role is set in `relay.config.json`.

## 1. Research

```powershell
.\scripts\relay.ps1 research "I want to add X. Research how it fits the code."
```

The research agent writes a research note and a spec. Read the spec, decide
the open questions, set `**Status:** approved`, then commit and push.

Every open question comes with a recommendation. To accept them all, add a
first bullet `- **Decided (<date>):** all with their recommendation` to the
section; name the exceptions in the same line or decide them one by one with a
`**Decided:**` bullet. In an approved spec, a question without a decision is
built with its recommendation, and `relay check` lists it as `info`. Several
specs can be decided in one sitting this way, e.g. in the morning after an
unattended research run.

```powershell
git add docs; git commit -m "spec: NNN ..."; git push
```

## 2. Run the task loop

```powershell
.\scripts\relay.ps1 run 001
```

For the next open task of spec 001:

1. **build**: a fresh worktree `../<repo>-001-tN` on branch
   `feature/001-...-taskN` is created from the latest main, and the build agent
   starts working right away. Type `/exit` when it is done.
2. **review**: the review agent runs format, lint and tests itself, checks the
   diff against the spec and gives a verdict. Type `/exit` when you have read it;
   the agents end with a "Next:" line that says this too.
3. **your choice**:
   - `s` commit, push, open a pull request, merge, remove the worktree
   - `f` relay hands the review's "Feedback for the build agent" to a new
     build session (via `.relay/feedback.md`, never committed), then the
     review agent checks again. If the feedback cannot be saved, relay resumes
     the build agent and asks you to paste it.
   - `q` stop; resume later with `.\scripts\relay.ps1 run 001`
4. With skills enabled, relay offers a retrospective (`retro` skill).
5. relay asks whether to continue with the next task.

Before the first task, `relay run` checks the spec (the same as
`.\scripts\relay.ps1 check 001`) and stops if a task lacks Files, Do or
Acceptance. It also warns about template hints and `<placeholders>` that were
copied into the spec instead of replaced. The menu shows the review round; from round 3 it suggests shipping
and moving leftover findings into a follow-up task.

Acceptance criteria marked `(manual)` (an interactive terminal, a browser)
are left open by the agents. relay lists them before the choice; check them
and tick them in the worktree's spec (the path is shown), not in the main
folder. `ship` asks again if boxes are still open, and also when files listed under
**Files** were not changed at all.

Read the diff yourself before pressing `s`, for example by adding the worktree
folder to your editor and opening its git panel.

## Unattended: autopilot

```powershell
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp -DryRun
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp
```

Builds all open tasks of approved specs without you on an integration branch,
with checks, review verdicts and feedback rounds, and keeps a draft pull
request to main. See [AUTOPILOT.md](AUTOPILOT.md).

## Unattended research: intake

```powershell
.\scripts\relay.ps1 intake                          # the tickets marked for research
.\scripts\relay.ps1 intake run -Ticket issues:11    # research one now
.\scripts\relay.ps1 intake run                      # all open ones (a timer calls this in the evening)
```

A GitHub issue with the label `relay-research` becomes a research note and a
draft spec on its own branch, with a draft pull request, without you. The
spec stays a draft until you approve it; nothing is built before that. Add a
source to `intake.sources` in `relay.config.json` first. See
[INTAKE.md](INTAKE.md) (in the relay repository).

## On a server: queue, gates, questions

```powershell
.\scripts\relay.ps1 queue add '004,007' -Branch mvp   # a timer calls: relay queue run
.\scripts\relay.ps1 approve 004-t2                  # a gate waits for you
.\scripts\relay.ps1 answer 004-t2 "text"            # an open question
.\scripts\relay.ps1 stop                            # emergency stop; stop -Clear goes on
```

A timer works off the queue; risky changes stop at a gate until you approve
them; questions reach you in the job's GitHub issue or by a notify command;
budgets limit every run. What stays with you: approve specs, open gates,
answer questions (or let the recommendation stand), merge to `main`, stop.
See [AUTOPILOT.md](AUTOPILOT.md#server-mode), the server setup in
[server/README.md](../server/README.md) and the board in [BOARD.md](BOARD.md).

## Overview and checks

```powershell
.\scripts\relay.ps1 status    # specs, tasks done, next task, open worktrees
.\scripts\relay.ps1 doctor    # required tools (FAIL) and optional ones (WARN)
.\scripts\relay.ps1 retro     # retrospective on the agent setup (needs skills)
.\scripts\relay.ps1 log       # logged sessions: tool calls, skills used vs expected
```

Add `-Log` to `run`, `build`, `review` or `research` to log that run. Logs and
Copilot transcripts go to `.relay/logs/` (not committed).

Skills live in `.claude/skills/` and are managed by relay. To update them,
run `update-skills.ps1` in the relay repository and `install.ps1` again here.

## Single steps

```powershell
.\scripts\relay.ps1 build  001 -Task 2
.\scripts\relay.ps1 build  001 -Task 2 -Continue   # give feedback
.\scripts\relay.ps1 review 001 -Task 2
.\scripts\relay.ps1 review 001 -Task 2 -Continue   # check again
.\scripts\relay.ps1 ship   001 -Task 2             # commit, push, PR
.\scripts\relay.ps1 ship   001 -Task 2 -Merge      # and merge + clean up
```

## Rules that keep it smooth

- Do not edit a spec on main while one of its tasks is open. The build agent
  ticks tasks in its pull request; parallel edits cause merge conflicts.
- Keep task headings as `### [ ] Task N - Title`. The scripts parse them.
- A task may add `- **Model:** strong` to be built with the review role's
  model (same provider only), or name a model directly
  (`- **Model:** opus`). Without the field the build role's model is
  used. `relay check` lists these tasks.
- Name the test seam of every task under **Tests at**. With the `tdd` skill,
  the build agent treats it as agreed and does not ask again.
- Nothing is committed without your explicit choice. Agents never commit,
  push or merge.
- Learning mode: tell the build agent "Only write the tests and signatures,
  leave the implementation to me."
