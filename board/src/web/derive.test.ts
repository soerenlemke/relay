// Tests for the shared calculations of the page.
import { describe, expect, it } from 'vitest';
import { baseState } from '../../e2e/fixtures.ts';
import { counts, openQuestions, recommendationOf, runLine, waitingCount } from './derive.ts';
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

  it('finds the recommendation in a question', () => {
    expect(recommendationOf('open question: **Which store?** Recommendation: local storage.')).toBe('local storage.');
    expect(recommendationOf('open question: no idea')).toBe('');
  });
});
