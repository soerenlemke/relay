# Contributing to relay

Thanks for helping. relay is small on purpose: plain files, one PowerShell
script, no service. Changes that keep it that way are the easiest to accept.

## Before you change something

- For anything larger than a fix, open an issue first and describe what got in
  your way, ideally from a real run. Most of relay's features came from
  watching real runs (`-Log`, `relay log`, `relay retro`).
- Agents never commit, push or merge. relay's script does the git work after a
  human confirms. Please keep it that way.
- Every optional part needs a fallback. If a tool, skill or the GitHub CLI is
  missing, relay must still work in a simpler way, and `relay doctor` should
  say what is missing.

## Rules for the scripts

- Windows PowerShell 5.1 compatible: no PowerShell 7-only syntax.
- ASCII only in `.ps1` files (5.1 reads files without a BOM as ANSI).
- Write files as UTF-8 without BOM (a BOM breaks agent frontmatter).
- Wrap native commands that write to stderr (git, gh) so they do not turn into
  terminating errors under `$ErrorActionPreference = 'Stop'`.
- Strings: `"${name}?"`, not `"$name?"` (that is a variable called `name?`).

## Testing

```powershell
pwsh -File tests/smoke.ps1          # PowerShell 7
powershell -File tests\smoke.ps1    # Windows PowerShell 5.1
```

The smoke test installs relay into a throwaway repository and drives every
command with stub agents (`tests/stubs/`), without network or AI services.
Add a check for every behaviour you change. CI runs it on Windows PowerShell
5.1, PowerShell 7 on Windows and PowerShell 7 on Linux.

## Skills

The skills in `vendor/mattpocock-skills/` are a pinned copy of
[mattpocock/skills](https://github.com/mattpocock/skills). Do not edit them
here; update them with `update-skills.ps1` and suggest changes upstream.
