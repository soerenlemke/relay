# Issue tracker: relay specs

This repository tracks planned work as spec files, not as issues.
Managed by relay; `install.ps1` overwrites this file.

## Conventions

- One spec per feature: `docs/specs/NNN-short-name.md`, following
  `docs/specs/_TEMPLATE.md`.
- Tasks are headings inside the spec: `### [ ] Task N - Title`. A ticked box
  (`[x]`) means the task is merged or in its pull request.
- Research notes live in `docs/research/NNN-short-name.md`.
- Every task is built in its own git worktree on the branch
  `feature/NNN-short-name-taskN` and shipped as its own pull request.

## When a skill says "publish to the issue tracker"

Write or update a spec in `docs/specs/` using the template. Do not create
issues in GitHub or elsewhere.

## When a skill says "fetch the relevant ticket"

Read the spec file named in the prompt and the task number given there.

## Pull requests

Write pull request bodies with the `pr` skill.
