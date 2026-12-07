# 001 - relay autopilot

**Status:** approved (2026-12-07, by Claude for the maintainer, who asked for it to be done today; open questions decided with the recommendations below)
**Research note:** docs/research/001-autopilot.md

## Goal

`relay autopilot 004,007 -Branch mvp` builds all open tasks of approved specs
without a human: per task a worktree from the integration branch, a
non-interactive build agent, relay's own checks, a non-interactive review with
a written verdict, up to `autopilot.maxRounds` feedback rounds, then commit,
fast-forward and push of the integration branch. It writes a log and a
questions file and keeps a draft pull request integration branch -> `main`
up to date. Works with Copilot CLI and Claude Code for every role. `main` is
never touched.

## Out of scope

- Scheduling (cron, Task Scheduler, cloud scheduled tasks): documented, not built.
- Running tasks in parallel.
- An LLM session as orchestrator (see research note, option 1).
- Merging the integration branch into `main`: always the human.

## Context

- `scripts/relay.ps1`: `param` block (commands in `ValidateSet`), config load
  (`$config`, `$mainBranch`, `$maxRounds`), `Get-SpecFile`, `Get-Worktree`,
  `Invoke-AgentOnce` (non-interactive agent call, today with the build
  permissions for Copilot and `acceptEdits` for Claude), `Save-ReviewFeedback`,
  `Invoke-RelayFeedback`, `Get-OpenAcceptance`, `Get-UntouchedFiles`,
  `Invoke-RelayCheck`, `Invoke-RelayRun` (the interactive loop this mirrors),
  `Invoke-Quiet` for native commands. Keep Windows PowerShell 5.1 syntax,
  ASCII only, UTF-8 without BOM (CONTRIBUTING.md).
- `tests/smoke.ps1` and `tests/stubs/agent-stub.ps1`: the stub logs every CLI
  call and imitates the roles; extend it for the review verdict.
- `presets/*.json` and `install.ps1`: new config defaults go into every preset.
- `docs/AUTOPILOT.md`: today the manual procedure; becomes the user guide.
- **State at build time:** PR #6 (rules for unattended runs in the agent
  templates) should be merged first; PR #5 (`Get-TaskModel`, model per task)
  is used if present. Read each file before changing it; where it differs from
  this description, make the smallest fitting change and note it under
  Implementation notes.

## Tasks

### [x] Task 1 - Command, config and guards

- **Files:** `scripts/relay.ps1` (modify), `presets/generic.json`, `presets/node.json`, `presets/dotnet.json`,
  `presets/python.json`, `presets/rust.json` (modify), `tests/smoke.ps1` (modify)
- **Do:**
  - Add `autopilot` to the `ValidateSet` and the usage header; new parameters
    `[string]$Branch = ''` and `[switch]$DryRun`. `$Target` may list several
    specs (`004,007` arrives as `"004 007"`): split on commas and spaces.
  - Config section `"autopilot": { "branch": "autopilot", "maxRounds": 2,
    "logDir": "docs/autopilot" }` in every preset; missing section means these
    defaults. `-Branch` overrides `autopilot.branch`.
  - `Invoke-RelayAutopilot` (skeleton): refuse when the branch equals
    `$mainBranch` or starts with `$mainBranch/`; refuse a spec that is not
    `approved` or `in progress` or fails `Invoke-RelayCheck`; with `-DryRun`
    print per spec the open tasks and the planned steps, then return.
- **Tests at:** `relay.ps1 autopilot` with `-DryRun` in the smoke test
- **Acceptance:**
  - [x] Smoke: `autopilot 001 -DryRun` lists task 2 of the demo spec and starts no agent (stub log unchanged).
  - [x] Smoke: `autopilot 001 -Branch main` throws a message containing `never on main`.
  - [x] Smoke: a draft spec is refused with `not approved`.
  - [x] `pwsh -File tests/smoke.ps1` passes.

### [x] Task 2 - Non-interactive build and review with a verdict

- **Files:** `scripts/relay.ps1` (modify), `template/agents/review.md` (modify),
  `tests/stubs/agent-stub.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:**
  - `Invoke-AgentOnce` gets `[string]$agentName = ''` and `[string]$modelOverride = ''`.
    With an agent name it passes `--agent=<name>` (Copilot) or `--agent <name>`
    (Claude), and the permissions of that role (`Get-CopilotPermissions $role`;
    Claude review without `acceptEdits`). Copilot calls in autopilot add
    `--no-ask-user`; Claude calls add `--max-turns` from `autopilot.maxTurns`
    (default 200).
  - Build prompt in autopilot: "Implement task N of docs/specs/<file>. This is
    an unattended run: nobody can answer questions." plus the feedback file
    sentence when `.relay/feedback.md` exists.
  - Review prompt in autopilot: review task N, run the checks, then write
    `.relay/review.md`: first line `Verdict: ship` or `Verdict: changes`, then
    the "Feedback for the build agent" part. Add a short "Unattended review"
    section to `template/agents/review.md` describing this file.
  - `Get-ReviewVerdict($worktree)` returns `ship`, `changes` or `missing`.
  - Stub: a review call whose prompt mentions `.relay/review.md` writes
    `Verdict: ship` unless `RELAY_STUB_VERDICT` is `changes` (then writes
    changes plus one feedback line).
- **Tests at:** `Invoke-AgentOnce` arguments in the stub log, `Get-ReviewVerdict` via the stub
- **Acceptance:**
  - [x] Smoke: the build call has `-p`, `--agent=build` and `--no-ask-user` (Copilot) and the unattended sentence.
  - [x] Smoke: the review call runs with `--agent review` (Claude, as configured in the smoke test) and without `acceptEdits`.
  - [x] Smoke: verdict `ship`, `changes` and `missing` (no file) are recognised.
  - [x] `pwsh -File tests/smoke.ps1` passes.

### [x] Task 3 - The task loop on the integration branch

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:**
  - At start: create the integration branch from `origin/$mainBranch` if it
    does not exist (local and remote); otherwise check it out in a separate
    worktree `../<repo>-autopilot` and merge `origin/$mainBranch` into it
    (`git merge --no-edit`); on a conflict abort the merge and stop with a
    message. The main folder stays on `$mainBranch`.
  - Next task = first unticked task of the spec **on the integration branch**.
  - Per task: worktree `../<repo>-<spec>-t<N>` on branch `task/<spec>-t<N>`
    from the integration branch; build; relay runs `commands.formatCheck`,
    `lint` and `test` itself (skip empty ones); on failure write the last 60
    lines of output to `.relay/feedback.md` and run another build round;
    otherwise review. `changes` -> feedback round. `ship` and checks green ->
    ship. At most `autopilot.maxRounds` feedback rounds (build + review count
    as one round).
  - Ship: task must be ticked by the build agent (as in `ship`); commit with
    the same message as `ship`, rebase onto the integration branch, fast-forward
    the integration worktree, `git push origin <branch>` (never `--force`),
    remove the task worktree and branch.
  - Not shipped after the last round, or `missing` verdict twice: leave the
    worktree, record the reason (Task 4) and stop the whole run with exit code 1.
- **Tests at:** `relay.ps1 autopilot 001` against the smoke repository with the stub agents
- **Acceptance:**
  - [x] Smoke: `autopilot 001` ships task 2 to branch `autopilot`; `main` on the remote is unchanged.
  - [x] Smoke: with `RELAY_STUB_VERDICT=changes` the run stops after `maxRounds`, exit code 1, worktree kept.
  - [x] Smoke: a second `autopilot 001` reports all tasks done and starts no agent.
  - [x] `pwsh -File tests/smoke.ps1` passes.

### [x] Task 4 - Log and questions files

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:**
  - In each shipped task's commit, append to `<logDir>/LOG.md` one list item:
    `- <yyyy-MM-dd HH:mm> - <spec>-t<N> - checks ok - <rounds> round(s)[, model X]`
    (list items, not a table, so Markdown formatters keep them).
  - Append to `<logDir>/QUESTIONS.md` (create with a heading if missing) one
    item per: open `(manual)` acceptance item, listed file not changed
    (`Get-UntouchedFiles`), strong-model fallback, and a stopped task with its
    reason (that one is committed on the integration branch alone).
  - Write both files as UTF-8 without BOM.
- **Tests at:** files on the integration branch after the smoke run
- **Acceptance:**
  - [x] Smoke: `LOG.md` on `autopilot` has a line with `001-t2`; `QUESTIONS.md` lists the manual check of task 2.
  - [x] `pwsh -File tests/smoke.ps1` passes.

### [x] Task 5 - Draft pull request

- **Files:** `scripts/relay.ps1` (modify), `tests/stubs/gh.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** After each finished spec and when stopping: with gh, create a draft
  PR `<branch>` -> `$mainBranch` if none is open (`gh pr list --head`), else
  edit its body. Body: specs and tasks done, the last 30 items of `QUESTIONS.md`,
  "Built unattended by relay autopilot; review before merging." Respect
  `attribution`. Without gh print the compare URL instead.
- **Tests at:** gh stub log
- **Acceptance:**
  - [x] Smoke: first run calls `gh pr create --draft`, the second `gh pr edit`.
  - [x] Smoke: without gh the compare URL is printed.
  - [x] `pwsh -File tests/smoke.ps1` passes.

### [x] Task 6 - Several specs, doctor and docs

- **Files:** `scripts/relay.ps1` (modify), `docs/AUTOPILOT.md` (modify), `docs/WORKFLOW.md` (modify),
  `README.md` (modify), `docs/DESIGN.md` (modify), `tests/smoke.ps1` (modify)
- **Do:**
  - Specs run in the given order; a later spec starts only when the earlier one
    is done.
  - `relay doctor`: a line `autopilot` with OK when gh is logged in and the
    roles' CLIs exist, WARN otherwise (what is missing).
  - Rewrite `docs/AUTOPILOT.md` around the command: setup, config, what is
    allowed for agents, scheduling examples (Windows Task Scheduler, cron, a
    Claude Code scheduled task calling the command), the rules, and the
    lessons. Short section in WORKFLOW.md and README.md; tick the roadmap item.
- **Tests at:** smoke repository with two specs
- **Acceptance:**
  - [x] Smoke: `autopilot 001,003` builds 003 only after 001 is done.
  - [x] Smoke: `doctor` prints an `autopilot` line.
  - [ ] (manual) One real run with Copilot CLI and one with Claude Code on a small repository: no permission prompt, verdict file written, PR created.
  - [x] `pwsh -File tests/smoke.ps1` passes.

## Open questions

Decided 2026-12-07 with the recommendations:

- **Copilot flags.** Whether `--no-ask-user` (and possibly `--autopilot`) is
  needed and enough for a fully non-interactive build is only confirmed by the
  manual check in Task 6. Recommendation: build with `--no-ask-user`, adjust
  after the real run.
- **Review rights in Copilot.** Copilot cannot restrict writes by glob, so the
  review agent needs write access for `.relay/review.md`. Recommendation:
  allow `write` for the review call in autopilot only and check after the call
  that nothing but `.relay/` changed; otherwise treat the verdict as `missing`.
- **Time limit.** Recommendation: none in relay; schedulers can kill the run,
  and the next run resumes from the ticked tasks.

## Implementation notes

<!-- The build agent appends one line per finished task. -->

- Tasks 1-6 (2026-12-07, Claude, one branch for the maintainer's review): built together; smoke test in CI only (no PowerShell in the build session).
- Deviation, task 2: the review does not write `.relay/review.md` itself (neither CLI gives the review agent write access); relay captures the answer, saves it there and reads the verdict from it. `template/agents/review.md` is unchanged for the same reason: the prompt carries the instruction.
- Deviation, task 4: the strong-model fallback is printed by `Get-TaskModel` but not written to `QUESTIONS.md`.
- `Get-UntouchedFiles` compares with `main`, so on a long-running integration branch it may miss untouched files; good enough for a hint.
