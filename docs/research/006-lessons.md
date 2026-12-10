# 006 - Lessons from unattended runs (research note)

As of 2026-12-10. Sources: Mitchell Hashimoto's writing and interviews on how
he works with agents, a report on how his company Superlogical works, and a
reading of relay at commit 6fc1d39. The task log of one real project was counted afterwards; see
"What a real project shows".

## What others do

1. **Engineer the harness.** Hashimoto's rule: whenever an agent makes a
   mistake, change its environment so it does not make that mistake again.
   First a line in AGENTS.md, then a tool or a check the agent can run. He
   calls this harness engineering.
   (https://mitchellh.com/writing/my-ai-adoption-journey)
2. **Always have an agent doing something.** While he codes, an agent plans or
   researches; while an agent codes, he reviews. Slow jobs start before breaks
   and at the end of the day.
   (https://newsletter.pragmaticengineer.com/i/188952833/key-observation-from-mitchell)
3. **Review moves behind the push.** At Superlogical a small team pushes to
   main; an AI reviews before the push, people and an AI review after it.
   Second hand, from
   https://www.devas.life/i-moved-my-projects-into-a-monorepo-for-better-agentic-coding/
   (the original post was not read).
4. **A green check that lies is worse than none.** The same article drops a
   build tool because its cache reported a broken project as passing: agents
   see green and move on.
5. **Mechanical mistakes get a check, not a rule.** The vendored `retro` skill
   says the same: a fixed pattern belongs in a linter, hook or CI job; only
   judgement calls belong in written standards
   (`vendor/mattpocock-skills/skills/retro/SKILL.md`).

## What relay has today

- Item 2 and 3 exist: `relay autopilot`, `relay queue`, gates, budgets, the
  question channel and one draft pull request per run (docs/AUTOPILOT.md).
  relay keeps the merge to `main` with a person; that stays.
- Item 4: relay runs `formatCheck`, `lint` and `test` itself and does not take
  the agent's word for it (`Invoke-AutopilotChecks`).
- Item 1 exists only by hand: `relay retro` starts the `retro` skill in an
  interactive session. It needs skills, a person, and session logs on the
  same machine.
- In an unattended run the material for item 1 is thrown away. Every feedback
  round writes `.relay/feedback.md` in the task worktree (a failing check with
  the last lines of its output, or the review's "Feedback for the build
  agent"). The build agent reads it, relay deletes it, and the `.relay`
  folder is removed before the commit. `runs.jsonl` keeps only the number of
  builds and rounds. After a night with 30 tasks nobody can say which mistake
  came back five times.

## Gap

relay counts feedback rounds but learns nothing from them. The step from "the
review asked for changes" to "this check, gate or rule would have prevented
it" is missing in unattended runs, which is where most tasks are built.

## Risks of closing it

- **Agents rewriting their own rules.** A lesson that is applied without a
  person lets an agent loosen the rules it is checked against. Lessons must be
  proposals, and the agent setup itself needs a gate.
- **Secrets in kept output.** The tail of a failing check can contain tokens
  or personal data from test output. Kept feedback is committed to the
  integration branch like `runs.jsonl`, so it needs a size limit and a way to
  turn it off.
- **Noise.** A lessons section that repeats every review comment will be
  skipped. Lessons need counts and should prefer one concrete change over
  many vague ones.
- **Cost.** One more model call per run. It must respect the budget and never
  fail a run that built everything.

## What a real project shows

Checked on 2026-12-10 after the first draft: the task log of the TypeScript
web app from specs 001 and 002 (`docs/mvp/PROTOKOLL.md` on its `mvp` branch,
6 to 10 December 2026, written by the shell copy of the relay loop, so there
is no `runs.jsonl`).

- About 338 log lines, nearly all of them one task each.
- At least 42 of them (12 %) name a correction round after the review: 35
  "after one round", 6 "small rework", 1 other wording. A looser search for
  any mention of a round or rework finds 110 lines (33 %), so the real share
  is somewhere in between.
- 4 lines name two or more rounds.
- The log says that a round happened and what the task ended up doing. It
  never says what the review or the failing check complained about. Tests are
  mentioned most often in the notes of tasks with a round (23 lines), then
  end-to-end tests (11) and deviations from the spec (8), but that is the
  wording of the result, not of the feedback.

So rounds are common enough to matter, and the feedback itself is lost, which
is exactly what Task 1 of the spec changes.

## What this note does not show

Whether the lost feedback had repeatable causes. The log cannot answer that.
The first real run after Task 1 can: read its `feedback.jsonl` before judging
how useful the lessons step of Tasks 2 and 3 is.
