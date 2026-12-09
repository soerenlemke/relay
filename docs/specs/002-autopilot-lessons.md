# 002 - Autopilot lessons: lock, fewer pushes, decided questions, test guide

**Status:** done (2026-12-09; approved 2026-12-09, by the maintainer: all open questions decided with their recommendations)
**Research note:** docs/research/002-autopilot-lessons.md

## Goal

Make long unattended runs safer and cheaper, and the result easier to review:
two autopilot runs can no longer work on the same branch at once, autopilot
pushes less often (fewer CI minutes on private repositories), `relay check`
knows decided questions and required sections, and the draft pull request
gets one section per finished spec that a human can test from.

## Out of scope

- Locks across machines (lock commits, remote checks).
- Changing the user's CI workflow files. relay documents a snippet only.
- Reading CI results or billing state from GitHub.
- A `relay approve` command (see Open questions).

## Context

- `scripts/relay.ps1`: config defaults around line 77 (`$autopilot` hashtable,
  keys copied from `$config.autopilot`), `Invoke-RelayCheck` (status line, task
  sections, template leftovers, open-question count), `Invoke-AutopilotTask`
  (commit, rebase, `merge --ff-only`, `push` per task), `Update-AutopilotPr`
  (body from `LOG.md` and `QUESTIONS.md`), `Invoke-RelayAutopilot` (spec loop,
  `-DryRun`), `Stop-AutopilotTask`, `Get-OpenAcceptance`.
- `tests/smoke.ps1` drives every command with stub agents in a throwaway repo
  with a local bare origin; the autopilot block starts at `# --- autopilot`.
  Every behaviour change gets a check there.
- Rules from `CONTRIBUTING.md`: Windows PowerShell 5.1 compatible, ASCII only
  in `.ps1`, UTF-8 without BOM for written files, wrap native commands.
- Presets in `presets/*.json` carry the default config; `install.ps1` keeps an
  existing `relay.config.json`, so new keys need defaults in the script.

## Tasks

### [x] Task 1 - Lock against a second autopilot run

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** Before `Initialize-Integration`, `Invoke-RelayAutopilot` takes a lock
  `.relay/autopilot-<branch>.lock` in the repository root (branch name with
  `/` replaced by `-`). Content: one JSON line with `pid`, `branch`,
  `started` (ISO time) and `host` (`[Environment]::MachineName`). If the file
  exists and its process is still running on this host (`Get-Process -Id`),
  stop with "Another autopilot run is active on <branch> since <started>
  (pid <pid>). Wait for it or remove <path> if it is stale." and exit code 1.
  A lock whose process is gone, or from another host, older than
  `autopilot.staleLockHours` (default 24), is replaced with a warning. New
  switch `-Wait`: instead of stopping, check every 60 seconds until the lock is
  free (no time limit; the scheduler can kill it). The lock is removed in a
  `finally`, also when a task stops the run. `-DryRun` takes no lock but says
  whether one is held. `relay status` shows an active lock.
- **Tests at:** `relay autopilot` in `tests/smoke.ps1`.
- **Model:** strong
- **Acceptance:**
  - [x] A lock file with the pid of a running process (the test's own `$PID`)
        makes `autopilot` stop with exit code 1, the message names the branch,
        and no agent is started
  - [x] A lock with a pid that does not exist is replaced, the run goes on, and
        the lock file is gone afterwards
  - [x] After a run that stops on a task, the lock file is gone
  - [x] `-DryRun` with a held lock reports it and creates no lock
  - [x] `pwsh -File tests/smoke.ps1` passes; the Windows PowerShell 5.1 job in
        CI passes

### [x] Task 2 - Push per spec instead of per task

- **Files:** `scripts/relay.ps1` (modify), `presets/*.json` (modify),
  `tests/smoke.ps1` (modify)
- **Do:** New config key `autopilot.push`: `task` (push after every task, as
  today), `spec` (push after the last task of each spec, the new default) or
  `end` (push once when the run ends). The integration worktree keeps the
  commits locally in between. Whatever the mode, the run pushes before it
  stops on a failed task and before `Update-AutopilotPr`, so the remote never
  lacks finished work when the run ends. The pull request is created or updated
  only after a push. `-DryRun` names the push mode. Add `"push": "spec"` to the
  `autopilot` block of every preset. An unknown value stops the run before any
  agent starts, naming the allowed values.
- **Tests at:** the remote of the smoke repository (`git log origin/<branch>`)
  and a stub `git` call count in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] With `push: spec` and two specs of 2 and 1 tasks, the remote branch is
        updated twice (count the pushes, e.g. with a pre-receive hook on the
        bare origin that appends to a file)
  - [x] With `push: task` the count equals the number of tasks (today's
        behaviour)
  - [x] With `push: end` there is one push; a run that stops on a task still
        pushes the tasks finished before it
  - [x] `push: sometimes` stops with a message that names `task, spec, end`
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 3 - `relay check`: decided questions and required sections

- **Files:** `scripts/relay.ps1` (modify), `presets/*.json` (modify),
  `tests/smoke.ps1` (modify)
- **Do:** (1) In "Open questions", a bullet counts as decided when it starts
  with `Decided` or `**Decided` (case-insensitive), or with one of the
  words in the new config list `spec.decidedMarkers` (default
  `["Decided"]`; a German project adds `"Entschieden"`). A decided bullet
  also settles the bullets below it when it says "all" or "the rest" (keep it
  simple: if the first bullet of the section is decided and contains
  `recommendation`, all bullets count as decided). (2) The warning becomes
  "N open question(s) without a decision" and lists the first three by line
  number. For an approved spec, an undecided question that contains
  `Recommendation` (or `Empfehlung`, via the same marker list idea:
  `spec.recommendationMarkers`, default `["Recommendation"]`) is an `info`
  line "decided by its recommendation when built", not a warning. (3) New
  config list `spec.requiredSections` (default empty): every entry must exist
  as a `## ` heading, else `FAIL` "missing section ## <name>". Defaults for
  both keys in the script, `spec` block with the defaults in every preset.
- **Tests at:** `relay check` output in `tests/smoke.ps1` with small spec files.
- **Acceptance:**
  - [x] A spec with one decided and one undecided question warns about exactly
        one
  - [x] An approved spec whose only undecided question has a recommendation
        gets no warning but an `info` line
  - [x] `"requiredSections": ["Privacy"]` and a spec without `## Privacy`:
        `relay check` reports `FAIL` and `autopilot` refuses the spec
  - [x] `"decidedMarkers": ["Decided", "Entschieden"]` accepts a German line
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 4 - One pull request section per finished spec

- **Files:** `scripts/relay.ps1` (modify), `tests/smoke.ps1` (modify)
- **Do:** `Update-AutopilotPr` adds, after "Done", a section per spec of the
  run whose tasks are all ticked on the integration branch: heading
  `## <spec number> - <spec title>` (from the spec's first line), the task
  titles as a list, then "Try it:" with every `(manual)` acceptance item of
  that spec (text after `(manual)`), and "Left for you:" with the spec's lines
  from `QUESTIONS.md`. Sections of specs from earlier runs stay: read the
  current body (`gh pr view <branch> --json body`), keep everything between
  `<!-- relay:spec NNN -->` and `<!-- /relay:spec NNN -->` markers of other
  specs and any text outside the relay markers, replace only the sections of
  this run. Without `gh`, write the same text to
  `<logDir>/PULL_REQUEST.md` on the integration branch, so the compare link
  plus that file still work.
- **Tests at:** the body file passed to the `gh` stub (`tests/stubs/gh.ps1`
  records its arguments; extend it to keep `--body-file` contents) and
  `PULL_REQUEST.md` in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] After a run over two specs the body has two spec sections with their
        task titles and `(manual)` items
  - [x] Text that a human added to the body outside the relay markers is still
        there after the next run
  - [x] Without a usable `gh`, `PULL_REQUEST.md` exists on the branch with the
        same sections
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 5 - Templates: decisions, offline tests, network scripts

- **Files:** `template/docs/specs/_TEMPLATE.md` (modify),
  `template/agents/build.md` (modify), `template/agents/research.md` (modify),
  `tests/smoke.ps1` (modify, only if it checks template text)
- **Do:** (1) `_TEMPLATE.md`, "Open questions": each bullet has the form
  "- **<question>** Recommendation: <answer>." and the comment explains that
  the approver adds "- **Decided (<date>):** ..." at the top. (2) `build.md`,
  unattended section, three new rules: an undecided open question in an
  approved spec counts as decided with its recommendation (say so in the
  implementation notes); tests never call real network services, use fixtures,
  fakes or stubs; a script that must fetch data from the network is tested
  with small fixtures, its real run is listed as a `(manual)` step, and
  generated data files stay empty or minimal as the spec says. (3)
  `research.md`: every open question gets a recommendation; for specs that are
  written while another run is active, write them on a side branch, never on
  the integration branch.
- **Tests at:** `relay check` on the template (no FAIL) in `tests/smoke.ps1`.
- **Acceptance:**
  - [x] `relay check` on a copy of the new template reports no `FAIL`
  - [x] The three build rules and two research rules are in the templates,
        each in one or two sentences
  - [x] `pwsh -File tests/smoke.ps1` passes

### [x] Task 6 - Docs

- **Files:** `docs/AUTOPILOT.md` (modify), `README.md` (modify),
  `docs/WORKFLOW.md` (modify, only the part about open questions)
- **Do:** `docs/AUTOPILOT.md`: the lock and `-Wait` under "What it does" and
  "Running it without you" (a scheduler entry per run with `-Wait` is the way
  to queue runs); `push` in "Configuration"; a section "CI minutes" with a
  workflow snippet (`paths-ignore` for the log dir, `concurrency` with
  `cancel-in-progress` for pull requests, and the advice that one green run on
  the newest commit at the end is enough); a note that GitHub shows jobs that
  were never started for billing reasons as failures; "Usage limits": run the
  same command again, it resumes. New lessons at the end, one line each, from
  the research note. `README.md`: config reference for `autopilot.push`,
  `autopilot.staleLockHours`, `spec.requiredSections`, `spec.decidedMarkers`,
  `spec.recommendationMarkers`, and `-Wait`. `docs/WORKFLOW.md`: how to decide
  open questions in batches.
- **Tests at:** none (docs); the smoke test stays green.
- **Acceptance:**
  - [x] Every new config key and switch is in `README.md` with its default
  - [x] The CI snippet in `docs/AUTOPILOT.md` is valid YAML (parse it once)
  - [x] `pwsh -File tests/smoke.ps1` passes

## Open questions

- **Decided (2026-12-09):** all questions below with their recommendation.
- **Default push mode?** Recommendation: `spec`. `task` gives the most
  frequent backup but burns CI minutes; `end` loses the visible progress.
- **`relay approve`?** A command that sets `**Status:** approved (<date>:
  <note>)` and adds the "Decided" line would save typing when approving many
  specs. Recommendation: not now; see how often it is needed after this spec.
- **Lock per branch or per repository?** Recommendation: per branch, so two
  integration branches can run at once on purpose.
- **German markers in the defaults?** Recommendation: no; defaults stay
  English, projects add their own words in the config.

## Implementation notes

<!-- The build agent appends one line per finished task. -->

- Task 1: lock in `.relay/autopilot-<branch>.lock`; `RELAY_LOCK_POLL_SECONDS` shortens the `-Wait` interval for tests. `-Wait` itself has no smoke check (it would need a second process).
- Task 2: `Initialize-Integration` no longer pushes; the first push comes with the first finished spec (or task), so a run without changes starts no CI. A `finally` pushes unpushed commits after an unexpected error. The push count is checked through the reflog of the bare origin (`core.logAllRefUpdates`), which works on Windows without hooks. The agent stub got `RELAY_STUB_CHANGES_SPEC` for a stop in the second spec of a run.
- Task 3: only top-level bullets count as questions now (sub-bullets used to count too). A first bullet that is decided and mentions a recommendation settles the whole section. An empty marker list in the config keeps the default, because it would match every line.
- Task 4: `PULL_REQUEST.md` is written on every run, not only without `gh`: it is the same text, it costs no extra push (it goes into the spec's push; in push mode `task` into the task's push), and the branch then carries its own summary. The summary (log and questions) is a marked block too, so human text around it survives; a body from an older relay without markers is replaced once. The `gh` stub keeps the last `--body-file` next to its log and serves `pr view` from `RELAY_STUB_PR_BODY`.
- Task 5: the first acceptance item could not hold as written: a copy of the template already failed `relay check` before this spec (task 2 of the template has no acceptance boxes). The smoke test now checks that the template's example question counts as a placeholder, not as an open question.
- Task 6: docs for the lock, `-Wait`, push modes, CI minutes (snippet parsed as YAML), usage limits, batch decisions and the new config keys; six new lessons.
