# Design notes

## Decisions

- **Plain files, no service.** Agents, templates and one script. Easy to audit
  and to get approved in companies.
- **Roles are tool-independent.** One agent body per role in
  `template/agents/`, rendered into both Copilot (`.github/agents/*.agent.md`)
  and Claude Code (`.claude/agents/*.md`) formats by `install.ps1`.
- **Git does the plumbing, not the agent.** Worktrees, branches, commits and
  PRs are created by the script. Agents are denied commit, push and merge.
- **One task = one worktree = one PR.** Every task starts from the latest main,
  so merged work is always visible to the next task.
- **The spec is the handoff.** The research agent writes precise tasks so a
  small model can implement them. The build agent ticks the task and its
  acceptance criteria in its PR.
- **Review is separate from build.** A stronger model checks the cheap model's
  work and drafts feedback; the human decides.
- **Skills are an optional, vendored layer.** relay ships a pinned copy of
  selected mattpocock/skills and copies it into `.claude/skills` (read by
  Copilot CLI and Claude Code), so no plugin marketplace is needed.
  `update-skills.ps1` pulls a newer upstream version; `SOURCE.json` records the
  commit. Plugins remain an alternative (`skills.source`). Agents get "use if
  available" hints, relay writes the per-repo docs the skills expect, and every
  step has a fallback. Skills with their own issue-tracker planning flow are
  left out so there is only one process.
- **relay only touches what it installed.** `.relay-managed.json` records
  relay's skill folders and their content hash (line endings normalized, so a
  CRLF checkout counts as unchanged). Foreign or edited skills are kept and
  reported; `-ForceSkills` overrides.
- **Every optional part degrades.** No gh: PR link instead of PR. No skills:
  plain agents and PR body. `relay doctor` shows which mode a repo is in.
- **Windows PowerShell 5.1 compatible.** Company machines often have nothing
  newer. Scripts are ASCII-only, files are written as UTF-8 without BOM.

## Known limits

- Copilot CLI cannot restrict writes to a folder by glob, so research writes
  in Copilot need confirmation.
- `build -Continue` resumes the most recent Copilot/Claude session; if another
  session was used in between, the wrong one may be resumed.
- Copilot Free only offers automatic model selection.
- Web search for research may be blocked behind corporate proxies.
- The slash command for user-invoked skills (`retro`) differs between tools
  and plugin versions; it is configurable in `skills.retroCommand`.
- Vendored skills are only as fresh as the last `update-skills.ps1` run.
- Skill logging relies on PreToolUse hooks. The name of the skill tool and
  its input field are not documented in the same way by both tools, so the
  hook matches loosely (tool name contains "skill", or a `SKILL.md` read).
  The raw entries in `.relay/logs/tools.jsonl` are kept for checking.
- The logging hook lives in `.claude/settings.local.json` only while a relay
  session runs. If relay is killed hard, remove the file by hand.

## Roadmap

- [ ] Test on a .NET repository with Copilot only (GitHub Enterprise)
- [x] `relay status`: show specs, open tasks, worktrees
- [x] `relay doctor` and optional skills (mattpocock/skills)
- [x] `relay check`, review rounds in `run`, contribution guide and templates,
  warning for listed files that were not changed
- [ ] `relay done`: spec lifecycle and summary (idea from OpenSpec)
- [x] Grok Build as a third provider (`grok`, experimental; real-run check open)
- [ ] Optional `copilot-cloud` build provider (Copilot coding agent)
- [ ] `Depends on:` between tasks, parallel independent tasks
- [x] `(manual)` acceptance items, main-folder spec guard, `attribution`
  option, relay version in `doctor`
- [x] Retro after spec 001: ship warns about open acceptance items, Copilot
  never sees `run_dynamic_workflow` (`copilot.excludedTools`), steadier
  feedback and PR body prompts, GLOSSARY.md may be absent
- [x] `f` hands the review feedback to the build agent automatically
- [x] Optional logging: tool calls and skills per session (`-Log`, `relay log`)
- [x] `relay autopilot`: unattended runs on an integration branch
  ([AUTOPILOT.md](AUTOPILOT.md)); Copilot flags still to confirm in a real run
- [ ] Bitbucket / GitLab support for `ship`
- [ ] Cross-platform CLI (single binary) instead of PowerShell
- [ ] Org-wide rollout via `.github-private` agents
- [x] Lessons: feedback rounds kept (`feedback.jsonl`), `relay lessons`,
  lessons at the end of an autopilot run and in the pull request, gate
  `agent-setup` (spec 006)
- [x] `relay intake`: unattended research from tickets (GitHub issues with
  a label) into draft specs ([INTAKE.md](INTAKE.md), spec 007); real-run
  check with Copilot CLI open
- [ ] Ticket sources Jira and a command (spec 008)
