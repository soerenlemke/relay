// Small calculations on the relay state that several views share: the state
// line of a run, what waits for a person, counts. No React here, so Vitest
// can test it directly.

import type { Gate, Question, RelayState, Spec } from './types.ts';

/** "Run on mvp: spec 051, task 4 of 12, since 07:40", or "Idle". */
export function runLine(state: RelayState, time: (iso: string | null) => string): string {
  const lock = state.locks[0];
  if (!lock) return 'Idle';
  const since = lock.started ? `, since ${time(lock.started)}` : '';
  const job = state.queue.find((j) => j.state === 'running' && j.branch === lock.branch);
  const specNumbers = job ? job.specs : state.specs.filter((s) => s.group === 'progress').map((s) => s.number);
  const current = specNumbers
    .map((n) => state.specs.find((s) => s.number === n))
    .find((s): s is Spec => !!s && s.done < s.total);
  if (!current) return `Run on ${lock.branch}${since}`;
  const task = current.tasks.find((t) => !t.done);
  return `Run on ${lock.branch}: spec ${current.number}, task ${task ? task.number : current.done + 1} of ${current.total}${since}`;
}

/** Gates that wait for an approval. */
export function waitingGates(state: RelayState): Gate[] {
  return state.gates.filter((g) => !g.approved);
}

/** Questions asked by relay ("open question: ...") that nobody answered yet. */
export function openQuestions(state: RelayState): Question[] {
  return state.questions.filter((q) => q.key && /^open question:/i.test(q.text) && q.answers.length === 0);
}

/** The recommendation in a question text ("... Recommendation: 8080."), or ''. */
export function recommendationOf(text: string): string {
  const match = /recommendation\W*\s*(.*)$/i.exec(text);
  return match?.[1]?.trim() ?? '';
}

/** Gates waiting plus open questions: the Inbox badge. */
export function waitingCount(state: RelayState): number {
  return waitingGates(state).length + openQuestions(state).length;
}

export interface Counts {
  tasksDone: number;
  tasksTotal: number;
  specsInProgress: number;
  waiting: number;
}

export function counts(state: RelayState): Counts {
  return {
    tasksDone: state.specs.reduce((sum, s) => sum + s.done, 0),
    tasksTotal: state.specs.reduce((sum, s) => sum + s.total, 0),
    specsInProgress: state.specs.filter((s) => s.group === 'progress').length,
    waiting: waitingCount(state),
  };
}
