# 006 - Lessons: learn from the feedback rounds of unattended runs

**Status:** approved (2026-12-10, by the maintainer in chat: all open questions with their recommendations)
**Research note:** docs/research/006-lessons.md

## Goal

After an unattended run, relay shows which mistakes came back and proposes one
concrete change for each (a check, a gate, a rule in AGENTS.md or a change to
the spec template), so the next run does not repeat them. A person decides
which proposals are taken; agents never change their own setup unnoticed.

## Out of scope

- Applying a lesson automatically, or a `relay lesson accept` command. A
  person edits the files or writes a spec.
- Lessons for interactive `relay run` sessions (`relay retro` stays as it is).
- Showing lessons on the board (`board/`); the pull request and `LESSONS.md`
  are enough for the first version.
- Comparing lessons across integration branches or repositories.
- Parallel tasks, Bitbucket or GitLab pull requests (separate roadmap items).

## Context

- `scripts/relay.ps1`, `Invoke-AutopilotTask`: a failing check writes
  `.relay/feedback.md` in the task worktree ("The check '<command>' failed
  ..." plus `$checks.tail`); a review with `Verdict: changes` writes the part
  from "Feedback for the build agent" on. The file is deleted after the next
  build, and the whole `.relay` folder is removed before the commit.
- `Add-RunRecord` appends one JSON line per task to `runs.jsonl` in
  `autopilot.logDir` (run id in `$script:runId`, branch in
  `$script:runBranch`). A shipped task writes it in the task worktree, so it
  is part of the task commit; `Stop-AutopilotTask` writes it in the
  integration worktree (`$intDir`) and commits there.
- `Add-AutopilotLine` writes `LOG.md` and `QUESTIONS.md` as list items, not
  tables (formatters rewrite tables).
- `New-AutopilotBlocks` builds the pull request text as an ordered map of
  blocks between `<!-- relay:<key> -->` markers; `Merge-AutopilotBody` keeps
  text a person added. `Save-AutopilotSummary` writes `PULL_REQUEST.md`.
- `Invoke-AgentOnce 'review' ...` runs the review role non-interactively and
  returns its text in `.output`; cost and tokens are added to the run by
  `Read-ClaudeJson`.
- Config defaults live in hashtables near the top of the script (see
  `$autopilot`); `install.ps1` keeps an existing `relay.config.json`, so new
  keys need defaults in the script. Presets in `presets/*.json` carry the
  config for new installs, including `gates`.
- Budgets and the stop switch are checked before each task
  (docs/AUTOPILOT.md, "Budgets and the stop switch").
- `tests/smoke.ps1` drives every command with stub agents (`tests/stubs/`) in
  a throwaway repository. Every behaviour change gets a check there.
- Rules from `CONTRIBUTING.md`: Windows PowerShell 5.1 compatible, ASCII only
  in `.ps1`, UTF-8 without BOM for written files, wrap native commands, every
  optional part needs a fallback.

## Tasks

### [x] Task 1 - Keep the feedback of every round

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** New config block `lessons` with defaults in the script:
  `keepFeedback` (true), `maxFeedbackChars` (4000), `auto` (`onFeedback`),
  `maxLessons` (7). In `Invoke-AutopilotTask`, every time `.relay/feedback.md`
  is written, also append one JSON line to `feedback.jsonl` in
  `autopilot.logDir` of the task worktree: `run`, `branch`, `spec`, `task`,
  `round`, `kind` (`check` or `review`), `command` (the failing check command,
  empty for a review), `time` (ISO) and `text` (the feedback, cut to
  `maxFeedbackChars` with ` [cut]` appended when it was longer). A shipped
  task commits the lines with its task commit. When a task stops
  (`Stop-AutopilotTask`, exit code 1), the lines of that task are appended to
  `feedback.jsonl` in the integration worktree before its commit, so the
  feedback of a stopped task is not lost; a task that waits at a gate (code
  3) keeps them in its worktree and commits them when it ships. With
  `keepFeedback: false` nothing is written. `-DryRun` says whether feedback
  is kept.
- **Tests at:** `relay autopilot` in `tests/smoke.ps1`.
- **Model:** strong
- **Acceptance:**
  - [x] A stub run where the check fails once and then passes leaves exactly
        one line with `kind` `check`, the task's spec and number and round 1
        in `feedback.jsonl` on the integration branch
  - [x] A stub run where the review says `Verdict: changes` once leaves one
        line with `kind` `review` whose text starts at "Feedback for the build
        agent"
  - [x] A task that stops after the last round leaves its feedback lines on
        the integration branch, each line once
  - [x] A feedback text longer than `maxFeedbackChars` is cut and ends with
        ` [cut]`; every line of the file parses as JSON
  - [x] With `"lessons": { "keepFeedback": false }` no `feedback.jsonl` exists
        after the run
  - [x] `pwsh -File tests/smoke.ps1` passes; the Windows PowerShell 5.1 job in
        CI passes

### [x] Task 2 - `relay lessons`: numbers and proposals

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify),
  `tests/stubs/agent-stub.ps1` (modify, only if the stub needs a lessons
  answer)
- **Do:** New command `relay lessons [-Branch <b>] [-Run <id>]` (add it to the
  `ValidateSet` and the usage header). It reads `feedback.jsonl`,
  `runs.jsonl` and `QUESTIONS.md` from the integration worktree of the branch
  (default `autopilot.branch`) for one run (default: the newest run id in
  `runs.jsonl`) and writes `LESSONS.md` in `autopilot.logDir`, committed on
  the integration branch as `docs(autopilot): lessons of run <id>`. The file
  has two parts per run, newest run first, older runs kept:
  1. `## Run <id> (<date>)` and a list "Numbers", computed by relay without a
     model: tasks built, tasks with at least one feedback round, feedback
     rounds by kind, the check command that failed most often with its count,
     stopped tasks with their reasons.
  2. A list of lessons from the review role, called once and
     non-interactively with the feedback lines, the numbers and the relevant
     `QUESTIONS.md` lines in the prompt. The prompt asks for at most
     `maxLessons` lessons, most frequent first, only for causes seen in this
     run, each as a heading `### L<n> - <title>` followed by the bullets
     `- **Seen in:**` (tasks, count), `- **Kind:**` (one of `check`, `gate`,
     `rule`, `spec-template`, `none`), `- **Change:**` (the file and the text
     or command to add) and `- **Why:**`; it says that a mechanical mistake
     gets a `check`, not a `rule`, and that the answer is the single line
     `No lessons.` when nothing repeats or nothing concrete can be proposed.
  relay writes the answer below the numbers. An answer without any `### L`
  heading and without `No lessons.` is written under `### Unparsed answer`
  with a warning; the command still ends with exit code 0. Without feedback
  lines for the run, relay writes the numbers and `No feedback rounds in this
  run.` and calls no agent. The command never changes any file outside
  `autopilot.logDir`. Its cost is added to the run cost when the agent
  reports it.
- **Tests at:** `relay lessons` in `tests/smoke.ps1`.
- **Model:** strong
- **Acceptance:**
  - [x] After a stub run with one check round and one review round,
        `relay lessons` writes `LESSONS.md` with a `## Run` heading, the
        numbers (2 tasks with feedback or the counts the test set up) and the
        stub's lesson headings, and commits it on the integration branch
  - [x] After a stub run without feedback rounds, `relay lessons` starts no
        agent and `LESSONS.md` says `No feedback rounds in this run.`
  - [x] A stub answer without lesson headings ends up under
        `### Unparsed answer` and the exit code is 0
  - [x] Running the command twice for the same run replaces that run's
        section instead of adding a second one
  - [x] `git status` in the integration worktree is clean after the command,
        and the diff of its commit touches only files in `autopilot.logDir`
  - [x] `pwsh -File tests/smoke.ps1` passes; the Windows PowerShell 5.1 job in
        CI passes

### [x] Task 3 - Lessons at the end of an autopilot run and in the pull request

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** When an autopilot run ends (all tasks done, a task stopped, or a
  budget reached; not at a gate and not when the stop switch is set), relay
  runs the lessons step of Task 2 for this run before the last
  `Save-AutopilotSummary` and push, depending on `lessons.auto`:
  `onFeedback` (default) only when this run has at least one line in
  `feedback.jsonl`, `always`, or `never`. An unknown value stops the run
  before any agent starts, naming the allowed values. When `budget.maxCostUsd`
  is already reached, only the numbers are written (no agent call). A failure
  in the lessons step never changes the run's exit code: relay prints a
  warning and adds `- lessons: failed, <reason>` to `QUESTIONS.md`.
  `New-AutopilotBlocks` gets a block `lessons` after `summary`: `## Lessons`,
  the numbers of the newest run and the lesson headings with their `Kind` and
  `Change` lines, then "Details: <logDir>/LESSONS.md. Nothing here is applied
  automatically." The block is left out when `LESSONS.md` has no section for
  the run. `-DryRun` names the `lessons.auto` mode.
- **Tests at:** `relay autopilot` in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] A stub run with one feedback round ends with `LESSONS.md` on the
        integration branch and a `<!-- relay:lessons -->` block in
        `PULL_REQUEST.md`
  - [x] A stub run without feedback rounds and `auto: onFeedback` starts no
        lessons agent and has no lessons block
  - [x] With `"lessons": { "auto": "never" }` no lessons agent starts even
        after feedback rounds
  - [x] A lessons agent that fails (stub exits with an error) leaves the run's
        exit code unchanged and a `lessons: failed` line in `QUESTIONS.md`
  - [x] `autopilot -DryRun` prints the lessons mode; `"auto": "sometimes"`
        stops the run before any agent starts
  - [x] `pwsh -File tests/smoke.ps1` passes; the Windows PowerShell 5.1 job in
        CI passes

### [x] Task 4 - Gate for the agent setup, rule for the build agent, docs

- **Files:** `presets/*.json` (modify), `scripts/relay.ps1` (modify),
  `template/agents/build.md` (modify), `docs/AUTOPILOT.md` (modify),
  `README.md` (modify), `docs/DESIGN.md` (modify), `tests/smoke.ps1` (modify)
- **Do:** Add a gate `agent-setup` to the `gates` of every preset: `AGENTS.md`,
  `.claude/**`, `.github/agents/**`, `.github/copilot-instructions.md`,
  `relay.config.json`, `scripts/relay.ps1`, `scripts/relay-hook.ps1`.
  `relay doctor` warns (no failure) when `gates` exist but none of them
  matches `AGENTS.md`, with the snippet to add. In the unattended section of
  `template/agents/build.md` add: do not change the agent setup (the paths
  above) unless the task's **Files** list names the file; propose such a
  change in the spec's implementation notes instead. Document the feature in
  `docs/AUTOPILOT.md` (new section "Lessons" after "Run record": what is
  kept, the `lessons` config, `relay lessons`, the pull request block, that a
  person applies lessons, and a warning that kept check output can contain
  secrets with `keepFeedback: false` and `maxFeedbackChars` as the answers),
  add the command to the README command list and tick a new roadmap line in
  `docs/DESIGN.md`.
- **Tests at:** `relay doctor` and `relay autopilot` in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] Every `presets/*.json` parses and has a gate named `agent-setup`
  - [x] In a stub run with the generic preset, a task whose diff changes
        `AGENTS.md` stops at the gate `agent-setup` with exit code 3
  - [x] `relay doctor` warns for a config whose gates do not cover
        `AGENTS.md` and does not warn for the generic preset
  - [x] `docs/AUTOPILOT.md` has a section "Lessons" that names all four
        `lessons` keys with their defaults
  - [x] `pwsh -File tests/smoke.ps1` passes; the Windows PowerShell 5.1 job in
        CI passes
  - [ ] (manual) Run autopilot on a real spec with a deliberately failing
        lint rule in the first build; the draft pull request shows a lessons
        section that names the lint command and proposes one concrete change

## Open questions

- **Decided (2026-12-10):** all with their recommendations. The first
  question is answered by the data in the research note: build it.
- **Is this worth building now?** The research note has no data from a real
  run. Recommendation: before approving, count the tasks with `rounds > 0`
  in the `runs.jsonl` of the last real project; build this spec only if they
  are more than a handful and their feedback shows repeated causes.
- **Where is the feedback kept?** Recommendation: in `autopilot.logDir` on the
  integration branch, like `runs.jsonl`, cut to `maxFeedbackChars`; it is
  visible in the pull request diff and survives a lost machine. A local
  `.relay/` file would be lost on servers that are rebuilt.
- **When does the lessons step run by itself?** Recommendation: `onFeedback`,
  so a clean run costs no extra model call.
- **Which role writes the lessons?** Recommendation: the review role (strong
  model, already non-interactive and read-only by its instructions).
- **Should existing installs get the `agent-setup` gate?** Recommendation: no
  silent change; `relay doctor` warns and prints the snippet, because
  `install.ps1` keeps an existing config.
- **Should `scripts/relay.ps1` be in the gate?** Recommendation: yes; a
  change to relay's own script inside a run is rare and worth a look. In the
  relay repository itself this means tasks on `scripts/relay.ps1` always
  wait at the gate; remove the two script paths from the gate there.

## Implementation notes

<!-- The build agent appends one line per finished task. -->

- Task 1 (2026-12-10): feedback lines are first written to
  `.relay/feedback-pending.jsonl` in the task worktree and reach
  `feedback.jsonl` when the task ships (task worktree) or stops (integration
  worktree), at the same moments as the run record. Writing them straight
  into the log folder of a kept worktree would have left committed lines
  there twice. Outside the Files list: `tests/stubs/checkcmd.ps1` got
  `RELAY_STUB_CHECK_ONCE` (fail once), needed for the "fails once, then
  passes" check. The feedback of the round that exceeds `maxRounds` is not
  kept (no feedback file is written then); the stop reason names the check.
  Smoke test green on Windows PowerShell 5.1, PowerShell 7 on Windows and
  Linux (CI run 48619157492).
- Task 2 (2026-12-10): `relay lessons` also pushes its commit (the spec only
  said "committed"), so the pull request shows it; it refuses while an
  autopilot run holds the lock on the branch, an unknown `-Run` and a branch
  without an integration branch. The instructions for the review role and
  the feedback go into `.relay/lessons-input.md` in the integration worktree
  instead of the prompt: a long prompt does not fit on a Windows command
  line, and characters like `<` break `.cmd` shims. The file is removed
  afterwards. The run's date in the heading comes from the run id. Text
  before the first `### L` heading of an answer is dropped. The stub got a
  lessons answer (`RELAY_STUB_LESSONS`). Smoke test green on all three
  platforms (CI run 48621264024).
- Task 3 (2026-12-10): the lessons step runs once per run, before the last
  summary and push: after the last spec, when a task stops (not at a gate)
  and when a budget ends the run (not with the stop switch). Its commit
  `docs(autopilot): lessons of run <id>` goes out with that push, no extra
  one. The pull request block is headed `## Lessons of run <id>`; a later
  run without lessons on the same branch leaves the older block in place
  (blocks are only replaced, never removed), the run id in the heading says
  which run it belongs to. `lessons.auto: always` still writes nothing for a
  run without any task. Run ids have a resolution of one second: two runs on
  one branch within the same second would share their lessons (the smoke
  test waits a second for that reason).
- Task 4 (2026-12-10): the gate went into all five presets as specified.
  `relay doctor` also prints an `ok` line when the gates cover `AGENTS.md`.
  The manual acceptance item (a real run with a failing lint rule) is open.
  Smoke test green on Windows PowerShell 5.1, PowerShell 7 on Windows and
  Linux (CI run 48625606950).
