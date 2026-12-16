# relay

[![smoke](https://github.com/soerenlemke/relay/actions/workflows/smoke.yml/badge.svg)](https://github.com/soerenlemke/relay/actions/workflows/smoke.yml)

**Spec-driven AI development with human checkpoints. Works with GitHub Copilot
alone (including GitHub Enterprise), with Claude Code, or a mix of both.**

relay installs a small set of plain files into any git repository: three agent
definitions, a spec template, an `AGENTS.md` block and one PowerShell script.
No service, no extra license, nothing to host. Everything is readable and
auditable.

```mermaid
flowchart LR
    Q([Your question]) --> R[Research<br/><i>strong model</i>]
    R --> S{{Spec with small tasks}}
    S -->|you approve| B[Build one task<br/><i>cheap model, own worktree</i>]
    B --> V[Review<br/><i>strong model, runs the checks</i>]
    V --> C{You decide}
    C -->|f: feedback| B
    C -->|s: ship| P[Commit, PR, merge<br/><i>done by relay, not the agent</i>]
    P -->|next task| B
    C -->|q: later| X([Stop])
```

- **Research** writes a spec with small, precise tasks.
- **Build** implements exactly one task in its own git worktree and stops.
- **Review** runs the checks itself, compares the diff with the spec and drafts
  feedback for the build agent.
- **You** approve the spec, read the diff and decide when to ship.

One task = one worktree = one branch = one pull request.

A typical task in `relay run`:

```
build agent works ......... "Next: type /exit to start the review."
review agent checks ....... verdict: needs changes, plus a feedback prompt
[s]hip / [f]eedback / [q]uit
f  -> the feedback goes to a new build session automatically, then review again
s  -> commit, push, pull request, merge, worktree removed
```

## Why

- **Cost**: the expensive model thinks (spec, review), a cheap model types
  (implementation of a precise task).
- **Control**: agents never commit, push or merge. Every spec and every diff
  passes a human.
- **Enterprise-friendly**: runs entirely on GitHub Copilot and GitHub
  Enterprise if that is all you have.
- **Measurable**: optional logging shows which tools and skills each agent
  session really used.

## Requirements

- git, PowerShell (Windows PowerShell 5.1, or PowerShell 7 on Windows and
  Linux; macOS should work but is untested)
- [GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/copilot-cli),
  [Claude Code](https://code.claude.com) and/or, experimental,
  [Grok Build](https://docs.grok.com/build/overview) (`grok`, beta, SuperGrok or X Premium+)
- Optional: [GitHub CLI](https://cli.github.com) for pull requests and merging
- Included and optional: [mattpocock/skills](https://github.com/mattpocock/skills)
  for test-first building, deeper reviews, PR bodies and retrospectives

Run `.\scripts\relay.ps1 doctor` in a repository to see what works and what
is missing. Everything marked optional can be absent: relay falls back to a
simpler behaviour.

## Install into a repository

```powershell
git clone https://github.com/soerenlemke/relay
.\relay\install.ps1 -Path C:\dev\my-repo            # detects rust, dotnet, node, python
.\relay\install.ps1 -Path C:\dev\my-repo -Preset dotnet
```

Then check `relay.config.json` in your repository and commit the new files.
Running `install.ps1` again updates the managed files and keeps your config.

## Configuration

`relay.config.json`:

```json
{
  "mainBranch": "main",
  "github": { "host": "" },
  "commands": {
    "format": "dotnet format",
    "formatCheck": "dotnet format --verify-no-changes",
    "lint": "dotnet build -warnaserror",
    "test": "dotnet test"
  },
  "shellAllow": ["dotnet"],
  "env": {},
  "roles": {
    "research": { "provider": "copilot", "model": "auto" },
    "build":    { "provider": "copilot", "model": "auto" },
    "review":   { "provider": "copilot", "model": "auto" }
  },
  "skills": {
    "enabled": true,
    "source": "vendored",
    "prBody": true,
    "retroCommand": { "claude": "/retro", "copilot": "/retro" }
  },
  "logging": { "enabled": false },
  "attribution": true,
  "run": { "maxRounds": 3 },
  "copilot": { "excludedTools": ["run_dynamic_workflow"] },
  "autopilot": { "branch": "autopilot", "push": "spec", "staleLockHours": 24 },
  "spec": {
    "requiredSections": [],
    "decidedMarkers": ["Decided"],
    "recommendationMarkers": ["Recommendation"]
  },
  "dashboard": { "branch": "", "files": [], "lines": 15, "refreshSeconds": 0 },
  "gates": [{ "name": "dependencies", "paths": ["package.json", "package-lock.json"] }],
  "budget": { "maxTasks": 30, "maxMinutes": 600, "maxPushes": 20, "maxCostUsd": 0 },
  "notify": { "command": "", "answerHours": 12, "maintainers": [] },
  "intake": { "sources": [] }
}
```

- `provider`: `copilot`, `claude` or `grok` (Grok Build, experimental), per role. See below.
- `model`: a model name your plan offers, or `auto`. Use a strong model for
  research and review and a cheap one for build.
- `github.host`: your GitHub Enterprise hostname, e.g. `github.example.com`
  or `example.ghe.com`. Leave empty for github.com.
- `shellAllow`: command prefixes agents may run without asking (build, test).
- `env`: extra environment variables; `{root}` is the repository root. The
  Rust preset uses it to share one build cache across all worktrees.

- `skills`: see [Skills](#skills-optional).
- `logging`: see [Logging](#logging-do-the-agents-use-the-skills).
- `attribution`: `false` turns off Claude Code's co-author lines and
  "Generated with" footers (`.claude/settings.json`) and removes such footers
  from PR bodies relay writes. Leave it out to keep your own settings.
- `run.maxRounds`: from this review round on, `relay run` suggests shipping
  and moving the remaining should/optional findings into a follow-up task.
- `copilot.excludedTools`: tools Copilot CLI should not even see
  (`--excluded-tools`). The default hides one that made small models loop.
- `autopilot`: integration branch, feedback rounds, log folder and more, see
  [docs/AUTOPILOT.md](docs/AUTOPILOT.md#configuration). `push` (default
  `spec`) says when the branch goes to the remote: after every `task`, after
  every `spec` or at the `end` of the run. `staleLockHours` (default 24): after
  how long a lock from another machine counts as stale.
- `spec.requiredSections` (default none): `## ` sections every spec must have,
  e.g. `["Privacy"]`; `relay check` fails without them and autopilot refuses
  the spec.
- `spec.decidedMarkers` (default `["Decided"]`) and
  `spec.recommendationMarkers` (default `["Recommendation"]`): words that mark
  a decided open question and a recommendation. Add your own language, e.g.
  `"Entschieden"` and `"Empfehlung"`.
- `dashboard`: for `relay dashboard`. `branch` (default: `autopilot.branch`)
  is the branch whose progress, log and commits the page shows; `files` (default
  none) are more files on that branch whose last lines appear, e.g. a project
  log; `lines` (default 15) is how many lines of each; `refreshSeconds`
  (default 0, off) makes the browser reload the page. See
  [docs/AUTOPILOT.md](docs/AUTOPILOT.md#dashboard).

- `gates` (default none; the presets ship dependency manifests and lock
  files (except `generic`), CI workflows, migrations and paths with `auth`, `security` or
  `crypto`): a task whose diff touches one of these globs waits for
  `relay approve` before it is committed. See
  [docs/AUTOPILOT.md](docs/AUTOPILOT.md#gates).
- `budget` (defaults 0 = no limit for every key; the presets set
  `maxTasks` 30, `maxMinutes` 600, `maxPushes` 20, `maxCostUsd` 0): limits per
  autopilot run, checked before each task; `maxCostUsd` counts only what the
  agent reports.
- `notify.command` (default empty): gets every message of an autopilot run
  (stops, gates, questions) on standard input, e.g. a `curl` to ntfy.
  `notify.answerHours` (default 12): how long an open question of a spec
  waits for an answer before its recommendation is built (only in runs with
  a question channel). `notify.maintainers` (default: the repository owner):
  GitHub logins whose `/relay` comments in a job's issue count. See
  [docs/AUTOPILOT.md](docs/AUTOPILOT.md#question-channel).
- `intake` (default: no source, so nothing happens): unattended research
  from tickets. `sources` names where the tickets come from (GitHub issues
  with a label); the other keys (`mode`, `output`, `writeBack`, `web` and
  more) are in [docs/INTAKE.md](docs/INTAKE.md#configuration).

After changing `commands`, Claude models or `skills`, run `install.ps1` again
so `AGENTS.md` and the agent files pick it up.

**Grok Build (experimental).** Grok Build has no flag to start a session as a
custom agent. relay passes the agent's instructions (the body of
`.github/agents/<role>.agent.md`) with `--rules`, the model with `-m`, and the
review agent runs without the `Edit` tool (`--disallowed-tools Edit`).
Non-interactive calls (`autopilot`, PR bodies, saved feedback) use `-p` with
`--always-approve`, because nobody can answer a prompt there. Grok Build reads
`AGENTS.md`; whether it uses relay's skills in `.claude/skills` is not
confirmed. Shell rules from `shellAllow` are not passed yet: in interactive
sessions Grok Build asks as configured in `~/.grok/config.toml`.

## Skills (optional)

relay ships a pinned copy of selected
[mattpocock/skills](https://github.com/mattpocock/skills) (MIT) in
`vendor/mattpocock-skills/`. With `skills.enabled`, `install.ps1` copies them
into the repository's `.claude/skills/`, where both Copilot CLI and Claude Code
pick them up. No plugin marketplace is needed, which also works in companies.

| Role / step | Skills | Effect |
|-------------|--------|--------|
| research | `grilling`, `grill-me`, `research`, `domain-modeling`, `codebase-design` | interviews you until the design is clear, cites primary sources, keeps `GLOSSARY.md` and ADRs |
| build | `tdd`, `codebase-design`, `diagnosing-bugs` | red-green-refactor through the seams named in the spec |
| review | `code-review` | Standards and Spec review in parallel sub-agents |
| ship | `pr` | PR body with summary, evidence and merge risk |
| after a task | `retro`, `writing-for-agents` | suggests improvements to the agent setup |
| any time | `handoff` | compacts a session so another agent can continue |

relay also writes `docs/agents/issue-tracker.md` and `docs/agents/domain.md`,
so the skills treat relay's spec files as the issue tracker. You do not need
`/setup-matt-pocock-skills`. relay deliberately leaves out the skills that
bring their own planning flow through an issue tracker (`to-spec`,
`to-tickets`, `implement`, `implement-spec`, `triage`, `wayfinder`).

### Updating the skills

```powershell
cd relay
.\update-skills.ps1                  # latest upstream main
.\update-skills.ps1 -Ref <commit>    # or a specific commit or tag
.\update-skills.ps1 -Add teach       # vendor an additional skill
pwsh -File tests/smoke.ps1           # check, then commit
.\install.ps1 -Path C:\dev\my-repo   # roll out to each repository
```

`vendor/mattpocock-skills/SOURCE.json` records the upstream commit. Each
repository gets a `.claude/skills/README-relay.md` with the same information.

### Your own skills are safe

`.claude/skills/.relay-managed.json` lists the skill folders relay installed,
with a hash of their content. `install.ps1` only replaces or removes a skill
when relay installed it and nobody changed it since:

- a skill you wrote yourself (same name or not) is never touched
- a relay skill you edited by hand is kept and reported
- `-ForceSkills` replaces both with relay's version

`install.ps1` and `relay doctor` also warn when a skill with the same name
exists in `.github/skills`, `.agents/skills` or your personal skill folders
(`~/.claude/skills`, `~/.copilot/skills`, `~/.agents/skills`), because it
would load twice or take precedence.

### Plugins instead of vendored copies

Set `"source": "plugin"` to use the tools' plugin marketplaces instead.
`install.ps1` then removes its copies, and you install once per machine:

```powershell
copilot plugin marketplace add mattpocock/skills
copilot plugin install mattpocock-skills@mattpocock
claude plugin install mattpocock-skills@claude-plugins-official
```

With plugins, Claude Code names the retro command `/mattpocock-skills:retro`;
set it in `skills.retroCommand`. Do not combine both sources: skills would
load twice (`relay doctor` warns about it).

### Fallbacks

If a skill is missing, agents continue without it. If writing the PR body
fails, `ship` uses a plain body. Set `skills.enabled` to `false` to turn all of
it off.

## Logging: do the agents use the skills?

Add `-Log` to any agent command (`run`, `build`, `review`, `research`,
`retro`), or set `"logging": { "enabled": true }` in `relay.config.json`:

```powershell
.\scripts\relay.ps1 run 001 -Log
.\scripts\relay.ps1 log            # last 10 sessions; -Last 30 for more
```

For each agent session relay puts a tool-call hook into
`.claude/settings.local.json` of the working folder (Claude Code and Copilot
CLI both read it) and restores the file afterwards. The hook,
`scripts/relay-hook.ps1`, appends every tool call to `.relay/logs/tools.jsonl`
and notes the skill when the agent calls its skill tool or reads a
`skills/<name>/SKILL.md`. `relay log` then shows per session:

```
20261205-101500-review-001-t1  [claude sonnet] 312s
  tool calls: 41   skills used: code-review
  ok    expected skill code-review was used
  transcript: C:\Users\you\.claude\projects\...\cs1.jsonl
```

Expected skills per role: build `tdd`, review `code-review`, PR body `pr`,
retro `retro`. Change them with `logging.expect`, e.g.
`"expect": { "build": ["tdd"], "research": ["grilling"] }`.
Copilot sessions are also saved as Markdown with `--share` next to the logs.
`.relay/` is ignored by git. If a tool or version does not run the hook,
`relay log` says "no tool calls recorded" instead of guessing.

## Usage

```powershell
.\scripts\relay.ps1 doctor                              # check the setup
.\scripts\relay.ps1 research "What do you want to build?"
# read and approve the spec, commit and push
.\scripts\relay.ps1 check 001                           # spec format, fields, large tasks
.\scripts\relay.ps1 autopilot 004,007 -Branch mvp          # unattended run, draft PR to main (-Wait: queue behind a running one)
.\scripts\relay.ps1 run 001                             # build, review, ship task by task
.\scripts\relay.ps1 status                              # specs, progress, open worktrees
.\scripts\relay.ps1 dashboard -Out .relay/dashboard.html  # the same and more as one HTML page
.\scripts\relay.ps1 log                                 # what the agents did (with -Log)
.\scripts\relay.ps1 retro                               # improve the agent setup
.\scripts\relay.ps1 lessons -Branch mvp [-Run id]        # what an autopilot run's feedback rounds teach (proposals, nothing applied)
.\scripts\relay.ps1 queue add '004,007' -Branch mvp       # server mode: queue a run (queue, queue run, queue remove <id>)
.\scripts\relay.ps1 approve 004-t2 [-By name]             # open a gate that waits for a person
.\scripts\relay.ps1 answer 004-t2 "text" [-By name]       # answer an open question
.\scripts\relay.ps1 spec-approve 007 -Decision "..." [-By "Name <mail>"]   # approve a draft spec on main
.\scripts\relay.ps1 stop [-Clear]                         # emergency stop before the next task
.\scripts\relay.ps1 state -Json                           # the state as JSON (for the board)
.\scripts\relay.ps1 intake run [-Ticket issues:11] [-DryRun]  # research the tickets marked for it, unattended (intake: list them)
```

Options of these commands: `-By` (default: `git config user.name`) names the
person; `-Branch` (default: `autopilot.branch`, for `answer` the branch of
the spec's queue job) the integration branch; `-Clear` removes the stop
switch; `-Json` prints the state as JSON. Exit codes of runs: 3 at a gate, 4
at a budget or the stop switch. Server mode is described in
[docs/AUTOPILOT.md](docs/AUTOPILOT.md#server-mode).

See [docs/WORKFLOW.md](docs/WORKFLOW.md) for the full workflow and single steps.
For unattended runs on an integration branch (`relay autopilot`), see
[docs/AUTOPILOT.md](docs/AUTOPILOT.md) (experimental). For unattended research
from tickets (`relay intake`: a GitHub issue with a label becomes a research
note and a draft spec overnight), see [docs/INTAKE.md](docs/INTAKE.md)
(experimental).

**relay board.** `board/` is an optional web service for teams: the state
live in the browser (runs, queue, specs, gates, questions, results) and every
human decision as a click (approve a gate, answer a question, queue a spec,
the emergency brake, approve a spec, tick manual checks). Logins come from
password hashes or the company's login proxy; only maintainers act. It needs
Node 24. See [docs/BOARD.md](docs/BOARD.md).

## GitHub Enterprise

relay works with Copilot alone on GitHub Enterprise (Server or Cloud with data
residency):

1. Set `"github": { "host": "github.example.com" }` in `relay.config.json`.
   relay sets `GH_HOST` and `COPILOT_GH_HOST` for every agent and `gh` call.
2. Sign in once per machine:
   ```powershell
   copilot login --host github.example.com
   gh auth login --hostname github.example.com
   ```
3. Run `.\scripts\relay.ps1 doctor`.

Things that differ in companies:

- Your administrators decide which models Copilot offers. Use `auto` or a
  model from the picker; `doctor` cannot see policies.
- Skills are copied into the repository (`skills.source: vendored`), so no
  plugin marketplace has to be allowed.
- Web search for the research agent may be blocked by a proxy. Research then
  works from the codebase only.
- Everything runs in Windows PowerShell 5.1, which every Windows machine has.

## Safety

- Agents cannot commit, push, merge, rebase or reset: these are denied for
  Copilot (`--deny-tool`) and Claude Code (`.claude/settings.json`). relay's
  script does the git work after you confirm.
- The review agent cannot write files; its sub-agent (`review-helper`) is
  read-only as well.
- Agents work in a separate worktree, never in your main folder.
- Read the diff before you ship. relay lists open acceptance items and asks
  before shipping a task with unchecked boxes. Criteria only a human can check
  are marked `(manual)` in the spec; the agents leave them open for you.
- A task that is ticked but did not change the files it lists is flagged
  before shipping ("ticked" is not the same as "done").

## What gets installed

| File | Managed by relay |
|------|------------------|
| `relay.config.json` | no, yours |
| `AGENTS.md` | only the block between `relay:begin` and `relay:end` |
| `.github/agents/{research,build,review}.agent.md` | yes |
| `.claude/agents/{research,build,review}.md` | yes |
| `.claude/agents/review-helper.md` (skills on) | yes, read-only sub-agent for `code-review` |
| `.claude/settings.json` | relay entries are merged in, yours are kept |
| `docs/specs/_TEMPLATE.md`, `docs/RELAY.md` | yes |
| `docs/agents/issue-tracker.md`, `docs/agents/domain.md` (skills on) | yes |
| `.claude/skills/<skill>/` (skills on, source `vendored`) | yes |
| `scripts/relay.ps1`, `scripts/relay-hook.ps1` | yes |
| `.gitignore` | adds `/.relay/` and `/.claude/settings.local.json` if missing |

## Development

`tests/smoke.ps1` installs relay into a throwaway repository and drives
research, build, review and ship end to end with stub agents (no AI service,
no network). CI runs it on Windows PowerShell 5.1, PowerShell 7 on Windows
and PowerShell 7 on Linux.

```powershell
pwsh -File tests/smoke.ps1
```

## Status

Early, but used for real work. relay was developed on
[crumbs](https://github.com/soerenlemke/crumbs), a Rust CLI and terminal
viewer, with Claude Code (research, review) and Copilot Free (build); its
`docs/specs/` show what relay specs look like in practice.

Issues and pull requests are welcome, see [CONTRIBUTING.md](CONTRIBUTING.md). See [docs/DESIGN.md](docs/DESIGN.md)
for decisions, known limits and the roadmap.

## License

MIT. `vendor/mattpocock-skills/` contains skills by Matt Pocock, MIT licensed,
see `vendor/mattpocock-skills/LICENSE`.
