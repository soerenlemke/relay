# 002 - Lessons from three more unattended days (research note)

As of 2026-12-09. Source: the same TypeScript web app as in spec 001, built
by scheduled cloud sessions with a shell copy of the relay loop from
2026-12-07 to 2026-12-09: about 60 more tasks in 17 specs, plus three
unattended research runs that wrote eleven specs for the maintainer to
approve in the morning. Each item below is something that went wrong or cost
time, and what fixed it.

## What happened

1. **Two runs on one integration branch.** Run 9 was scheduled to start when
   run 8 "looked finished" (no commit for 60 minutes). Run 8 was inside a long
   task, so both ran at once and pushed to the same branch. Fix that worked: a
   run counts as finished only when its last task is in the log, its section
   is in the pull request and there was no commit for 20 minutes. A pause alone
   never counts. relay's autopilot runs as one process, so the risk is two
   autopilot processes (two scheduler entries, a manual start next to a
   scheduled one). Nothing stops that today.
2. **CI minutes.** The repository is private. Autopilot pushes after every
   task, the draft pull request is open, so every task commit and every
   log-only commit started the full CI (format, lint, unit, build, e2e, image;
   about 10 minutes). The 2,000 free minutes of the month were gone in three
   days. After that GitHub did not start the jobs at all ("recent account
   payments have failed or your spending limit needs to be increased"), and
   every commit showed a red check although nothing was broken. The local
   checks of the loop stayed the real gate. One green CI run on the newest
   commit at the end would have been enough.
3. **Open questions and decisions.** Research ended every spec with open
   questions, each with a recommendation. The maintainer decided most of them
   in batches of four ("all recommendations", sometimes one change). The build
   agents then needed to know which questions were settled. What worked: a
   line "Decided (date): ..." at the top of the section and the rule that an
   undecided question in an approved spec counts as decided with its
   recommendation. `relay check` warns about every bullet in "Open questions"
   today, decided or not, so the warning turned into noise.
4. **A required section went missing.** The project made a privacy section
   ("what data, why, how long, who sees it; 'none' is valid") mandatory in its
   spec template. A spec written in another session lacked it, and only a human
   noticed. A configurable list of required sections would have caught it.
5. **The pull request was the test guide.** After each spec the run added a
   section to the draft pull request: what is new, how to try it ("probes"),
   what is left for a human. The maintainer tested from that. relay's
   autopilot body lists log lines and questions only.
6. **Scripts that need the network.** Several tasks added import scripts for
   open data (OSM extracts, holiday data, zone outlines). The build sandbox
   could not reach those hosts. What worked: test the script with small
   fixtures and fake binaries, leave the generated data empty, and list the
   real run as a manual step. The build agent template does not say this.
7. **Usage limits.** A run can stop half way when the model provider's usage
   limit is reached. Autopilot already resumes with the first unticked task;
   the docs do not say that this is the way back.

## Options considered

- Lock: a file in `.relay/` with process id, branch and start time, versus a
  lock commit on the integration branch. The file is enough for one machine
  and needs no push; a second machine is out of scope.
- Fewer CI runs: relay cannot change the user's workflow files, but it can
  push less often and document a CI snippet. Push modes `task` (today),
  `spec` and `end`; `spec` keeps the pull request useful during the run and
  cuts pushes by the number of tasks per spec.
