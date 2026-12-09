// Tests for the shared calculations of the page.
import { describe, expect, it } from 'vitest';
import { baseState } from '../../e2e/fixtures.ts';
import { counts, openQuestions, questionOnly, recommendationOf, runLine, waitingCount } from './derive.ts';
import type { RelayState } from './types.ts';

const state = () => baseState() as unknown as RelayState;
const time = () => '07:40';

describe('derive', () => {
  it('names the run: branch, spec, task of total, since', () => {
    expect(runLine(state(), time)).toBe('Run on mvp: spec 051, task 4 of 12, since 07:40');
    const idle = state();
    idle.locks = [];
    expect(runLine(idle, time)).toBe('Idle');
  });

  it('counts what waits for a person', () => {
    const s = state();
    expect(openQuestions(s).map((q) => q.key)).toEqual(['052-t1']);
    expect(waitingCount(s)).toBe(2);
    s.gates[0]!.approved = true;
    s.questions[1]!.answers = ['answer from ann: yes'];
    expect(waitingCount(s)).toBe(0);
    expect(counts(state())).toEqual({ tasksDone: 6, tasksTotal: 21, specsInProgress: 1, waiting: 2 });
  });

  it('groups the questions of one key, as relay asks and answers them', () => {
    const s = state();
    s.questions.push({ spec: '052', task: 1, key: '052-t1', text: 'open question: Which colour? Recommendation: green.', answers: [], line: '', lines: [] });
    expect(openQuestions(s)).toEqual([
      { key: '052-t1', texts: ['**Which store?** Recommendation: local storage.', 'Which colour? Recommendation: green.'] },
    ]);
    // relay writes an answer under the last question of the key: the key is done.
    s.questions[s.questions.length - 1]!.answers.push('answer from ann (2026-12-09 08:00): ok');
    expect(openQuestions(s)).toEqual([]);
    expect(waitingCount(s)).toBe(1);
  });

  it('closes a key when relay built it with its recommendation after the waiting time', () => {
    const s = state();
    s.questions.push({ spec: '052', task: 1, key: '052-t1', text: 'no answer after 12 h: open questions built with their recommendation', answers: [], line: '', lines: [] });
    expect(openQuestions(s)).toEqual([]);
  });

  it('finds the recommendation in a question', () => {
    expect(recommendationOf('**Which store?** Recommendation: local storage.')).toBe('local storage.');
    expect(recommendationOf('Which recommendation engine? Recommendation: X')).toBe('X');
    expect(recommendationOf('no idea')).toBe('');
    expect(questionOnly('Which store? Recommendation: local.')).toBe('Which store?');
  });
});
