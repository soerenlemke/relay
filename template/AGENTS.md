<!-- relay:begin -->
## Agent workflow (relay)

This repository uses a spec-driven agent workflow. See `docs/RELAY.md`.

1. **Research** (agent `research`) investigates and writes a spec to
   `docs/specs/NNN-short-name.md`. It never changes source code.
2. **Build** (agent `build`) implements exactly ONE task from an approved
   spec, in its own git worktree, then stops.
3. **Review** (agent `review`) checks the diff against the spec, explains it
   to the human and drafts feedback for the build agent.

A human approves every spec before implementation and every diff before merge.

### Conventions for agents

- Code comments are always written in English.
- Document for human readers: every module or file has a short header saying
  what it is for; non-obvious code has comments that explain *why*.
- Keep changes small: one task = one focused, reviewable diff.
- Prefer clarity over cleverness. No new dependencies without a note in the spec.
- Every behavior change comes with a test.
- Do not touch files that the spec does not list. If another file must change,
  stop and explain why instead of changing it.
  In an unattended run, where nobody can answer, change it only if the
  acceptance criteria cannot be met otherwise, minimally and with a test, and
  explain it in the spec's implementation notes.

### Commands

Main branch: `{{mainBranch}}`

- Format: `{{format}}`
- Format check: `{{formatCheck}}`
- Lint: `{{lint}}`
- Test: `{{test}}`
{{skillsBlock}}<!-- relay:end -->
