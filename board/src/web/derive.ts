// Small calculations on the relay state that several views share: the state
// line of a run, what waits for a person, counts. No React here, so Vitest
// can test it directly.

import type { Gate, RelayState, Spec } from './types.ts';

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

export interface OpenQuestion {
  /** "052-t1": what an answer names. */
  key: string;
  /** The questions asked under this key, without the "open question:" prefix. */
  texts: string[];
}

/**
 * Questions relay asked ("- 052-t1: open question: ...") that wait for a
 * person, one entry per key, oldest first. relay asks all open questions of
 * a spec under one key and goes on as soon as any answer for the key exists,
 * or after notify.answerHours ("no answer after ..."); then the key is done.
 */
export function openQuestions(state: RelayState): OpenQuestion[] {
  const byKey = new Map<string, OpenQuestion>();
  const closed = new Set<string>();
  for (const q of state.questions) {
    if (!q.key) continue;
    if (q.answers.length > 0 || /^no answer after/i.test(q.text)) closed.add(q.key);
    const match = /^open question:\s*(.*)$/i.exec(q.text);
    if (!match) continue;
    const entry = byKey.get(q.key) ?? { key: q.key, texts: [] };
    entry.texts.push(match[1] ?? '');
    byKey.set(q.key, entry);
  }
  return [...byKey.values()].filter((entry) => !closed.has(entry.key));
}

const RECOMMENDATION = /\bRecommendation:\s*/gi;

/** The text after the last "Recommendation:" ("... Recommendation: 8080." -> "8080."), or ''. */
export function recommendationOf(text: string): string {
  const matches = [...text.matchAll(RECOMMENDATION)];
  const last = matches.at(-1);
  return last ? text.slice((last.index ?? 0) + last[0].length).trim() : '';
}

/** The question without its recommendation part. */
export function questionOnly(text: string): string {
  const matches = [...text.matchAll(RECOMMENDATION)];
  const last = matches.at(-1);
  return (last ? text.slice(0, last.index) : text).trim();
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
