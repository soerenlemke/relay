// Overview: what runs now, the emergency brake, the queue (run now, add
// specs), counts, the last log lines and CI runs. Viewers see the same
// without buttons.

import { useState } from 'react';
import type { FormEvent } from 'react';
import { postAction, shortTime } from './api.ts';
import type { ActionResult } from './api.ts';
import { counts, runLine } from './derive.ts';
import type { Me, RelayState } from './types.ts';
import { ActionButton, Card, ResultLine } from './ui.tsx';

function AddSpecs({ branch }: { branch: string }) {
  const [specs, setSpecs] = useState('');
  const [target, setTarget] = useState(branch);
  const [result, setResult] = useState<ActionResult | null>(null);
  const submit = async (event: FormEvent) => {
    event.preventDefault();
    const answer = await postAction('queue-add', { specs, branch: target });
    setResult(answer);
    if (answer.ok) setSpecs('');
  };
  return (
    <form className="inline-form" onSubmit={(event) => void submit(event)} aria-label="Add specs">
      <label>
        Specs
        <input value={specs} onChange={(e) => setSpecs(e.target.value)} placeholder="004, 007" required />
      </label>
      <label>
        Branch
        <input value={target} onChange={(e) => setTarget(e.target.value)} required />
      </label>
      <button type="submit">Add specs</button>
      {result && <ResultLine result={result} />}
    </form>
  );
}

export function Overview({ state, me }: { state: RelayState; me: Me }) {
  const maintainer = me.role === 'maintainer';
  const line = runLine(state, shortTime);
  const c = counts(state);
  const running = state.locks.length > 0;
  const openJobs = state.queue.filter((job) => job.state !== 'done');
  const doneJobs = state.queue.filter((job) => job.state === 'done').slice(-3);

  return (
    <div className="view overview">
      <Card className={running ? 'state running' : 'state'}>
        <p className="state-line" data-testid="state-line">
          {line}
        </p>
        <div className="brake">
          {state.stop ? (
            <>
              <span className="stopped" data-testid="stop-state">
                Stopped by {state.stop.by}
                {state.stop.time ? ` at ${shortTime(state.stop.time)}` : ''}: runs stop before their next task.
              </span>
              {maintainer && <ActionButton label="Clear stop" action="stop-clear" />}
            </>
          ) : (
            <>
              <span className="sub" data-testid="stop-state">
                Emergency brake off.
              </span>
              {maintainer && (
                <ActionButton
                  label="Emergency stop"
                  action="stop"
                  className="danger"
                  confirm="Stop all runs before their next task?"
                  testId="brake"
                />
              )}
            </>
          )}
        </div>
      </Card>

      <div className="stats" aria-label="Counts">
        <div className="stat">
          <b data-testid="count-done">
            {c.tasksDone}/{c.tasksTotal}
          </b>
          <span>tasks done</span>
        </div>
        <div className="stat">
          <b data-testid="count-progress">{c.specsInProgress}</b>
          <span>specs in progress</span>
        </div>
        <div className="stat">
          <b data-testid="count-waiting">{c.waiting}</b>
          <span>waiting for you</span>
        </div>
      </div>

      <Card title="Queue">
        {openJobs.length === 0 && <p className="sub">No open jobs.</p>}
        <ul className="rows" data-testid="queue">
          {[...doneJobs, ...openJobs].map((job) => (
            <li key={job.id} className={`job ${job.state}`}>
              <span className="badge">{job.state}</span>
              <span>
                <b>{job.specs.join(', ')}</b> on {job.branch}
              </span>
              <span className="sub">
                job {job.id}
                {job.reason ? ` - ${job.reason}` : ''}
              </span>
            </li>
          ))}
        </ul>
        {maintainer && (
          <div className="actions">
            <ActionButton
              label="Run now"
              action="run-now"
              disabled={running || !!state.stop || openJobs.length === 0}
            />
            <AddSpecs branch={state.branch} />
          </div>
        )}
      </Card>

      <Card title="Last log lines">
        {state.log.length === 0 ? (
          <p className="sub">Nothing yet.</p>
        ) : (
          <ul className="lines" data-testid="log">
            {state.log.slice(-8).map((line, i) => (
              <li key={i}>{line}</li>
            ))}
          </ul>
        )}
      </Card>

      <Card title="CI">
        {state.ci === null ? (
          <p className="sub">CI runs are not available (no logged-in GitHub CLI on the server).</p>
        ) : state.ci.length === 0 ? (
          <p className="sub">No CI runs on {state.branch}.</p>
        ) : (
          <ul className="lines">
            {state.ci.map((run, i) => {
              const result = run.conclusion || run.status;
              return (
                <li key={i}>
                  <span className={result === 'success' ? 'ok' : /failure|cancelled|timed_out/.test(result) ? 'bad' : ''}>{result}</span>{' '}
                  {shortTime(run.created)} {run.sha} {run.title}
                </li>
              );
            })}
          </ul>
        )}
        {state.pr && (
          <p>
            <a href={state.pr.url} rel="noreferrer" target="_blank">
              Pull request
            </a>
          </p>
        )}
      </Card>
    </div>
  );
}
