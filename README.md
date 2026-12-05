# relay

**Spec-driven AI development with human checkpoints. Works with GitHub Copilot
alone (including GitHub Enterprise), with Claude Code, or a mix of both.**

relay installs a small set of plain files into any git repository: three agent
definitions, a spec template, an `AGENTS.md` block and one PowerShell script.
No service, no extra license, nothing to host. Everything is readable and
auditable.

```
research  ->  build  ->  review  ->  ship
(strong       (cheap      (strong     (commit, PR,
 model)        model,      model)      merge)
               own git
               worktree)
```

- **Research** writes a spec with small, precise tasks.
- **Build** implements exactly one task in its own git worktree and stops.
- **Review** runs the checks itself, compares the diff with the spec and drafts
  feedback for the build agent.
- **You** approve the spec, read the diff and decide when to ship.

One task = one worktree = one branch = one pull request.

## Why

- **Cost**: the expensive model thinks (spec, review), a cheap model types
  (implementation of a precise task).
- **Control**: agents never commit, push or merge. Every spec and every diff
  passes a human.
- **Enterprise-friendly**: runs entirely on GitHub Copilot and GitHub
  Enterprise if that is all you have.

## Requirements

- git, PowerShell (Windows PowerShell 5.1 or PowerShell 7)
- [GitHub Copilot CLI](https://docs.github.com/copilot/how-tos/copilot-cli)
  and/or [Claude Code](https://code.claude.com)
- Optional: [GitHub CLI](https://cli.github.com) for pull requests and merging

## Install into a repository

```powershell
git clone https://github.com/<you>/relay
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
  }
}
```

- `provider`: `copilot` or `claude`, per role.
- `model`: a model name your plan offers, or `auto`. Use a strong model for
  research and review and a cheap one for build.
- `github.host`: your GitHub Enterprise hostname, e.g. `github.example.com`
  or `example.ghe.com`. Leave empty for github.com.
- `shellAllow`: command prefixes agents may run without asking (build, test).
- `env`: extra environment variables; `{root}` is the repository root. The
  Rust preset uses it to share one build cache across all worktrees.

After changing `commands` or Claude models, run `install.ps1` again so
`AGENTS.md` and the agent files pick it up.

## Usage

```powershell
.\scripts\relay.ps1 research "What do you want to build?"
# read and approve the spec, commit and push
.\scripts\relay.ps1 run 001
```

See [docs/WORKFLOW.md](docs/WORKFLOW.md) for the full workflow and single steps.

## What gets installed

| File | Managed by relay |
|------|------------------|
| `relay.config.json` | no, yours |
| `AGENTS.md` | only the block between `relay:begin` and `relay:end` |
| `.github/agents/{research,build,review}.agent.md` | yes |
| `.claude/agents/{research,build,review}.md` | yes |
| `.claude/settings.json` | relay entries are merged in, yours are kept |
| `docs/specs/_TEMPLATE.md`, `docs/RELAY.md` | yes |
| `scripts/relay.ps1` | yes |

## Development

`tests/smoke.ps1` installs relay into a throwaway repository and drives
research, build, review and ship end to end with stub agents (no AI service,
no network). CI runs it on Windows PowerShell 5.1, PowerShell 7 on Windows
and PowerShell 7 on Linux.

```powershell
pwsh -File tests/smoke.ps1
```

## Status

Early. The workflow was developed on a Rust project with Claude Code
(research, review) and Copilot Free (build). See [docs/DESIGN.md](docs/DESIGN.md)
for decisions, known limits and the roadmap.

## License

MIT
