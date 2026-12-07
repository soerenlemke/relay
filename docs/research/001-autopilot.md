# 001 - relay autopilot (research note)

As of 2026-12-07. Issue: #1. Background: [docs/AUTOPILOT.md](../AUTOPILOT.md)
describes the manual version that built about 90 tasks unattended.

## Requirement

- Unattended runs over one or more approved specs, on an integration branch,
  never on `main`.
- Copilot CLI and Claude Code from the start, for every role (decision by the
  maintainer, 2026-12-07). The work use case is Copilot with GitHub Enterprise.
- Agents still never commit, push or merge; relay does the git work.

## Options for the orchestrator

1. **An LLM session as orchestrator** (what the manual runs did): a Claude Code
   session reads a plan and starts build and review agents as subagents.
   Flexible, but tied to one tool (Copilot CLI has no equivalent of the
   subagent and SendMessage flow), hard to test, and the orchestration itself
   costs tokens.
2. **relay.ps1 drives the loop and calls the agents non-interactively**
   (chosen). The same loop as `relay run`, with the human's choices replaced
   by rules: run the checks, read the review verdict from a file, decide.
   Works with both CLIs because both have a non-interactive mode, is
   deterministic and can be tested with the stub agents in the smoke test.
   Feedback goes to a new build session with `.relay/feedback.md`, as `f`
   already does in `relay run`.

## CLI facts

- Copilot CLI: `-p PROMPT` runs a prompt non-interactively and exits;
  `--agent=AGENT` selects a custom agent; `--allow-tool` / `--deny-tool`
  grant or deny tools without prompting; `--allow-all-tools` is described as
  required for programmatic use unless the needed tools are allowed one by
  one; `-s` prints only the agent's answer; `--no-ask-user` appears in the
  CI example; `--autopilot` enables "autopilot continuation in prompt mode".
  Sources: https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-programmatic-reference,
  https://docs.github.com/en/copilot/reference/copilot-cli-reference/cli-command-reference,
  https://docs.github.com/en/copilot/how-tos/copilot-cli/automate-copilot-cli/run-cli-programmatically
- Claude Code: `-p` runs non-interactively; `--allowedTools` adds tools that
  run without a prompt, in addition to settings.json; `--permission-mode`,
  `--max-turns` and `--output-format json` (result text, session id) are
  available in print mode.
  Sources: https://code.claude.com/docs/en/headless,
  https://docs.anthropic.com/en/docs/claude-code/cli-reference
- relay already has `Invoke-AgentOnce` (non-interactive, used for the PR body
  and to save review feedback) and permission lists per role
  (`Get-CopilotPermissions`, `.claude/settings.json`).

## Findings from the manual runs

- A permission prompt in a non-interactive agent blocks the whole run. Every
  tool an agent needs must be allowed up front; anything else must be denied,
  not asked.
- The review must end in a machine-readable verdict. In the manual runs the
  orchestrator read prose; relay needs a file, e.g. `.relay/review.md` with a
  first line `Verdict: ship` or `Verdict: changes`.
- Two feedback rounds were enough; after that the orchestrator decided.
- Task branches must not be named like `<integration>/<x>` (git ref clash).
- The integration branch must not be pushed to by anyone else during a run.
- Log and questions files must survive the repository's format check; plain
  Markdown list items are safer than tables.

## Open points (see spec)

- Exact Copilot flags for a fully non-interactive build (`--no-ask-user`,
  `--autopilot`) must be confirmed with a real CLI; the smoke test only sees
  the arguments.
