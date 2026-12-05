## Skills (use them if they are available, otherwise continue without)

- `grilling`: before researching, interview the human about the goal until
  every open branch of the design is resolved. Use it instead of the three
  short questions above.
- `research`: for external facts. Save the cited findings in
  `docs/research/NNN-short-name.md`.
- `domain-modeling`: when domain terms are unclear or used inconsistently.
  Keep `GLOSSARY.md` and `docs/adr/` up to date, as described in
  `docs/agents/domain.md`.
- `codebase-design`: when a task needs a new module or interface, use its
  vocabulary (deep modules, small interfaces, seams) to describe it.

For every task, fill in **Tests at** with the public interface (seam) the
tests go through. The build agent treats these seams as agreed with the human.
