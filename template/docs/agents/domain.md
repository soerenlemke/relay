# Domain docs

How agents use this repository's domain documentation. Managed by relay;
`install.ps1` overwrites this file.

## Read before exploring

- `GLOSSARY.md` at the repository root: the project's domain terms.
- `docs/adr/`: architecture decision records. Read the ones that touch the
  area you work in.

If these files do not exist yet, continue without them and do not ask for
them. They are created when a term or decision actually gets settled (for
example by the `domain-modeling` skill).

## Rules

- Use the glossary's terms in code, tests, specs and pull requests. Do not
  invent synonyms.
- If your work contradicts an ADR, say so explicitly instead of silently
  overriding it.
