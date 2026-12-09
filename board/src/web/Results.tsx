// Results: per spec with finished tasks, each task with its commit, rounds
// and minutes (run record) and a link to its diff; the "Try it" checklist
// from the (manual) acceptance items, ticked by maintainers and stored on
// the server with person and time; the pull request link.

import { useCallback, useEffect, useState } from 'react';
import { shortTime } from './api.ts';
import { Diff } from './Diff.tsx';
import type { Commit, Me, RelayState, Run, Spec } from './types.ts';
import { Card } from './ui.tsx';

interface Check {
  checked: boolean;
  by: string;
  time: string;
  text: string;
}

type SetCheck = (key: string, check: Check) => void;

/** The stored ticks, a reload, and a setter that shows a tick at once (before the server answers). */
function useChecks(): [Record<string, Check>, () => void, SetCheck] {
  const [checks, setChecks] = useState<Record<string, Check>>({});
  const load = useCallback(() => {
    fetch('/api/checks', { credentials: 'same-origin' })
      .then((res) => (res.ok ? (res.json() as Promise<Record<string, Check>>) : {}))
      .then(setChecks, () => undefined);
  }, []);
  useEffect(load, [load]);
  const setOne = useCallback<SetCheck>((key, check) => setChecks((all) => ({ ...all, [key]: check })), []);
  return [checks, load, setOne];
}

/** The newest commit and run record of a task. */
function commitOf(state: RelayState, spec: string, task: number): Commit | undefined {
  return state.commits.find((c) => c.spec === spec && c.task === task);
}
function runOf(state: RelayState, spec: string, task: number): Run | undefined {
  return [...state.runs].reverse().find((r) => r.spec === spec && Number(r.task) === task && r.result === 'shipped');
}

interface SpecResultProps {
  spec: Spec;
  state: RelayState;
  me: Me;
  checks: Record<string, Check>;
  reload: () => void;
  setCheck: SetCheck;
}

function SpecResult({ spec, state, me, checks, reload, setCheck }: SpecResultProps) {
  const maintainer = me.role === 'maintainer';
  const [error, setError] = useState<string | null>(null);
  const done = spec.tasks.filter((t) => t.done);
  const manual = spec.tasks.flatMap((t) => t.acceptance.map((a, i) => ({ task: t.number, index: i, item: a })).filter((x) => x.item.manual));

  const tick = async (task: number, index: number, text: string, checked: boolean) => {
    setCheck(`${spec.number}-t${task}#${index}`, { checked, by: me.name, time: new Date().toISOString(), text });
    const res = await fetch('/api/checks', {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ spec: spec.number, task, item: index, checked, text }),
    }).catch(() => null);
    setError(res && res.ok ? null : 'Could not save the tick.');
    reload();
  };

  return (
    <Card title={spec.title} className="spec-result">
      <p className="sub">
        {spec.done}/{spec.total} tasks done · {spec.status}
      </p>
      <ul className="rows" data-testid={`results-${spec.number}`}>
        {done.map((t) => {
          const commit = commitOf(state, spec.number, t.number);
          const run = runOf(state, spec.number, t.number);
          return (
            <li key={t.number}>
              <b>
                Task {t.number}: {t.title}
              </b>
              {commit ? (
                <a href={`#/results/${commit.short}`} data-testid={`diff-link-${spec.number}-t${t.number}`}>
                  {commit.short} diff
                </a>
              ) : (
                <span className="sub">commit not among the last ones</span>
              )}
              {run && (
                <span className="sub">
                  {run.rounds} round(s), {run.minutes} min
                  {run.costUsd !== null && run.costUsd !== undefined ? `, ${run.costUsd} USD` : ''}
                </span>
              )}
            </li>
          );
        })}
      </ul>
      {manual.length > 0 && (
        <>
          <h3 className="try">Try it</h3>
          <ul className="rows checklist" data-testid={`try-${spec.number}`}>
            {manual.map(({ task, index, item }) => {
              const key = `${spec.number}-t${task}#${index}`;
              const check = checks[key];
              return (
                <li key={key}>
                  <label>
                    <input
                      type="checkbox"
                      checked={!!check?.checked}
                      disabled={!maintainer}
                      onChange={(e) => void tick(task, index, item.text, e.target.checked)}
                    />{' '}
                    {item.text} <span className="sub">(task {task})</span>
                  </label>
                  {check && (
                    <span className="sub" data-testid={`check-${key}`}>
                      {check.checked ? 'ticked' : 'unticked'} by {check.by} at {shortTime(check.time)}
                    </span>
                  )}
                </li>
              );
            })}
          </ul>
        </>
      )}
      {error && <p className="note">{error}</p>}
    </Card>
  );
}

export function Results({ state, me, param }: { state: RelayState; me: Me; param: string }) {
  const [checks, reload, setCheck] = useChecks();
  if (/^[0-9a-f]{7,40}$/.test(param) && !/^\d{3}$/.test(param)) {
    return (
      <div className="view">
        <p>
          <a href="#/results">All results</a>
        </p>
        <Diff sha={param} />
      </div>
    );
  }
  // Finished specs first, then specs with some finished tasks; #/results/051 shows one spec.
  const withWork = state.specs.filter((s) => s.done > 0 && (!param || s.number === param));
  const finished = withWork.filter((s) => s.done === s.total);
  const partly = withWork.filter((s) => s.done < s.total);
  return (
    <div className="view results">
      {state.pr && (
        <p>
          <a href={state.pr.url} rel="noreferrer" target="_blank" data-testid="pr-link">
            Pull request of {state.branch}
          </a>
        </p>
      )}
      {withWork.length === 0 && <p className="sub">No finished tasks yet.</p>}
      {[...finished, ...partly].map((spec) => (
        <SpecResult key={spec.number} spec={spec} state={state} me={me} checks={checks} reload={reload} setCheck={setCheck} />
      ))}
    </div>
  );
}
