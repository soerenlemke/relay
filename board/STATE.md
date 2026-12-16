# relay state: the JSON the board reads

`relay state -Json [-Branch <integration branch>]` prints one JSON object on
standard output and nothing else. The board (`board/`) and the static
dashboard (`relay dashboard`) are both built from it. Field names are stable:
new fields may be added, existing ones keep their name and meaning.

Times are ISO 8601 strings. A field that has no value is `null`; a list
without items is `[]`.

## Top level

| Field | Type | Meaning |
| --- | --- | --- |
| `generated` | time | When the state was read. |
| `repo` | string | Repository name from the `origin` URL. |
| `branch` | string | Integration branch: `-Branch`, else `dashboard.branch`, else `autopilot.branch`. |
| `mainBranch` | string | `mainBranch` from `relay.config.json`. |
| `logBranch` | string | Branch the log, questions, runs and commits come from: `branch`, or `mainBranch` when `branch` is not on `origin` (then a note says so). |
| `logDir` | string | `autopilot.logDir` (where `LOG.md`, `QUESTIONS.md`, `runs.jsonl` live). |
| `notes` | string[] | Problems while reading, e.g. a failed `git fetch`. |
| `locks` | Lock[] | Autopilot runs that hold a lock now. |
| `stop` | Stop or null | The stop switch (`.relay/STOP`). |
| `queue` | Job[] | Jobs in `.relay/queue.json`, oldest first. `[]` without a queue. |
| `specs` | Spec[] | Every spec `docs/specs/NNN-*.md`: from the integration branch if it has it, else `main`, else the working tree. |
| `gates` | Gate[] | Tasks stopped at a gate (`.relay/gates.json`). |
| `questions` | Question[] | Lines of `QUESTIONS.md` on `logBranch` (last 200). |
| `log` | string[] | Lines of `LOG.md` on `logBranch` (last 200, headings skipped). |
| `files` | File[] | Extra files from `dashboard.files` with their last 200 lines. |
| `runs` | Run[] | Lines of `runs.jsonl` on `logBranch` (last 200). |
| `commits` | Commit[] | The last 30 commits of `logBranch`, newest first. |
| `ci` | CiRun[] or null | The last 5 CI runs of `branch`; `null` without a logged-in GitHub CLI. |
| `pr` | object or null | `{ "url": ... }` of the pull request from `branch`, when the GitHub CLI knows one. |
| `intake` | Ticket[] | Tickets that `relay intake` has dealt with (`.relay/intake.json`). `[]` without intake. |

## Lock

`branch`, `pid` (number), `host`, `started` (time).

## Stop

`by` (who set it), `time`, `via` (`command line` or `issue comment`).

## Job

| Field | Meaning |
| --- | --- |
| `id` | Job id as a string ("1", "2", ...). Ids never repeat. |
| `specs` | Spec numbers as strings, e.g. `["004", "007"]`. |
| `branch` | Integration branch of the job. |
| `state` | `waiting`, `running`, `done`, `stopped` or `gate`. |
| `added`, `started`, `ended` | Times, `null` until they happen. |
| `reason` | Why the job stopped or waits ('' otherwise). |
| `issue` | Number of the job's GitHub issue ('' without one). |

## Spec

| Field | Meaning |
| --- | --- |
| `number` | "004" |
| `name` | File name without `.md`: "004-server-mode". |
| `title` | First heading: "004 - Server mode: ...". |
| `status` | Text after `**Status:**`. |
| `group` | `progress`, `approved`, `draft` or `done` (as on the dashboard). |
| `done`, `total` | Ticked tasks and all tasks. |
| `next` | "Task 3: Title" of the first open task, '' when all are done. |
| `tasks` | Task[] |
| `questions` | SpecQuestion[]: bullets under "## Open questions". |

Task: `number`, `title`, `done` (bool), `model` ('' or the `**Model:**`
value), `acceptance`: list of `{ text, done, manual }`; `manual` is true for
items starting with `(manual)`, and `text` is given without that prefix.

SpecQuestion: `line` (line number in the spec), `text` (the bullet with its
continuation lines, without the leading "- "), `decided` (a decided marker
starts it, or the first bullet decides all), `recommendation` (text after the
recommendation marker, '' without one).

## Gate

| Field | Meaning |
| --- | --- |
| `key` | "004-t2" (spec and task), what `relay approve` takes. |
| `spec`, `task` | "004", 2 |
| `branch` | Integration branch of the stopped task. |
| `time` | When the gate stopped the task. |
| `gates` | List of `{ name, files }`: each gate that matched, with the changed files. |
| `approved` | true once `relay approve` recorded an approval for this gate; the next run commits the task. |
| `approvedBy` | Who approved, `null` while waiting. |

A gate "waiting for a person" is one with `approved: false`.

## Question

| Field | Meaning |
| --- | --- |
| `spec`, `task`, `key` | From a line `- 004-t2: ...`; '' / 0 / '' for other lines (e.g. "run stopped"). |
| `text` | The line after `004-t2: `. |
| `answers` | Indented lines below it (answers from people), as written. |
| `line` | The line as written in `QUESTIONS.md`. |
| `lines` | The line and its indented lines. |

The board counts a key as an open question (Inbox) while the key has a
line `open question: ...`, none of its lines has an answer, and no line says
`no answer after ...`: relay asks all open questions of a spec under one key
and goes on with the first answer or after `notify.answerHours`.

## Run

One record of `runs.jsonl` per task (spec 004, Task 5): `run` (run id),
`branch`, `spec`, `task`, `start`, `end`, `minutes`, `builds`, `rounds`,
`models` (`{ build, review }` as "provider/model"), `gates` (names), `result`
(`shipped`, `stopped` or `gate`), `reason`, `costUsd`, `inputTokens`,
`outputTokens` (null where the agent does not report them).

## Commit

`sha` (full), `short`, `date` (author date), `subject`, `spec` and `task`
when the subject ends with "(spec 004, task 2)", else `null`.

## CiRun

`created`, `status`, `conclusion` ('' while running), `sha` (7 characters),
`title`.

## Ticket

One ticket of `relay intake` (docs/INTAKE.md).

| Field | Meaning |
| --- | --- |
| `key` | `<source>:<id>`, e.g. "issues:11". |
| `state` | `researched`, `failed` or `skipped`. |
| `title` | Title of the ticket when it was researched. |
| `spec` | Number of the research note and draft spec, e.g. "012" ('' when it failed). |
| `branch` | Research branch ('' when it failed or the note went to the ticket as a comment). |
| `pr` | URL of the draft pull request, or the compare link ('' without). |
| `reason` | Why it failed ('' otherwise). |
| `time` | When relay last worked on it. |
