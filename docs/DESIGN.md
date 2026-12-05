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
- **Windows PowerShell 5.1 compatible.** Company machines often have nothing
  newer. Scripts are ASCII-only, files are written as UTF-8 without BOM.

## Known limits

- Copilot CLI cannot restrict writes to a folder by glob, so research writes
  in Copilot need confirmation.
- `build -Continue` resumes the most recent Copilot/Claude session; if another
  session was used in between, the wrong one may be resumed.
- Copilot Free only offers automatic model selection.
- Web search for research may be blocked behind corporate proxies.

## Roadmap

- [ ] Test on a .NET repository with Copilot only (GitHub Enterprise)
- [ ] `relay status`: show specs, open tasks, worktrees
- [ ] Bitbucket / GitLab support for `ship`
- [ ] Cross-platform CLI (single binary) instead of PowerShell
- [ ] Org-wide rollout via `.github-private` agents
