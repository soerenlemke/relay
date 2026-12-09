// Inbox: everything that waits for a person, newest first: gates (approve
// after a confirmation) and open questions (accept the recommendation or
// answer in words). What was done shows under "Done today" with who did it.

import { useState } from 'react';
import type { FormEvent } from 'react';
import { postAction, shortTime } from './api.ts';
import type { ActionResult } from './api.ts';
import { openQuestions, questionOnly, recommendationOf, waitingGates } from './derive.ts';
import type { OpenQuestion } from './derive.ts';
import type { Gate, Me, RelayState } from './types.ts';
import { ActionButton, Card, ResultLine } from './ui.tsx';

function GateItem({ gate, maintainer, repo }: { gate: Gate; maintainer: boolean; repo: string }) {
  return (
    <li className="inbox-item" data-testid={`gate-${gate.key}`}>
      <div className="item-head">
        <span className="badge bad-badge">gate</span>
        <b>{gate.key}</b>
        <span className="sub">{shortTime(gate.time)} on {gate.branch}</span>
      </div>
      {gate.gates.map((g) => (
        <div key={g.name}>
          <span>
            {g.name}: {g.files.length} file(s)
          </span>
          <ul className="files">
            {g.files.map((file) => (
              <li key={file}>
                <code>{file}</code>
              </li>
            ))}
          </ul>
        </div>
      ))}
      <p className="sub">
        The work is not committed yet; its diff is in the kept worktree {repo}-{gate.spec}-t{gate.task} on the server.{' '}
        <a href={`#/results/${gate.spec}`}>Earlier tasks of spec {gate.spec}</a>
      </p>
      {maintainer && (
        <ActionButton
          label="Approve"
          action="gate-approve"
          body={{ specTask: gate.key }}
          className="primary"
          confirm={`Approve gate ${gate.key}? The next run commits it.`}
        />
      )}
    </li>
  );
}

function QuestionItem({ question, maintainer }: { question: OpenQuestion; maintainer: boolean }) {
  const [answering, setAnswering] = useState(false);
  const [text, setText] = useState('');
  const [result, setResult] = useState<ActionResult | null>(null);
  const hasRecommendation = question.texts.some((t) => recommendationOf(t) !== '');
  const submit = async (event: FormEvent) => {
    event.preventDefault();
    const answer = await postAction('question-answer', { specTask: question.key, text });
    setResult(answer);
    if (answer.ok) setAnswering(false);
  };
  return (
    <li className="inbox-item" data-testid={`question-${question.key}`}>
      <div className="item-head">
        <span className="badge">question</span>
        <b>{question.key}</b>
      </div>
      {/* relay asks all open questions of a spec under one key; one answer covers them. */}
      {question.texts.map((t, i) => (
        <div key={i}>
          <p className="question-text">{questionOnly(t)}</p>
          {recommendationOf(t) && (
            <p className="sub">
              Recommendation: <span className="recommendation">{recommendationOf(t)}</span>
            </p>
          )}
        </div>
      ))}
      {maintainer && (
        <div className="actions">
          {hasRecommendation && <ActionButton label="Accept recommendation" action="question-accept" body={{ specTask: question.key }} className="primary" />}
          {!answering && (
            <button type="button" onClick={() => setAnswering(true)}>
              Answer
            </button>
          )}
        </div>
      )}
      {maintainer && answering && (
        <form className="answer" onSubmit={(event) => void submit(event)} aria-label={`Answer ${question.key}`}>
          <label>
            Your answer
            <textarea value={text} onChange={(e) => setText(e.target.value)} maxLength={2000} required />
          </label>
          <div className="actions">
            <button type="submit" className="primary">
              Send answer
            </button>
            <button type="button" onClick={() => setAnswering(false)}>
              Cancel
            </button>
          </div>
        </form>
      )}
      {result && <ResultLine result={result} />}
    </li>
  );
}

/** "answer from Bob (2026-12-09 07:37): text" -> who and when. */
function parseAnswer(line: string): { by: string; time: string; text: string } | null {
  const match = /^answer from (.+?) \((\d{4}-\d{2}-\d{2}[ T]\d{2}:\d{2})\):\s*(.*)$/.exec(line);
  return match ? { by: match[1]!, time: match[2]!, text: match[3]! } : null;
}

function today(): string {
  const d = new Date();
  return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
}

export function Inbox({ state, me }: { state: RelayState; me: Me }) {
  const maintainer = me.role === 'maintainer';
  // Gates carry a time and come first, newest first; questions have no time
  // in QUESTIONS.md, which grows at the end, so the last ones are the newest.
  const gates = [...waitingGates(state)].sort((a, b) => (b.time ?? '').localeCompare(a.time ?? ''));
  const questions = [...openQuestions(state)].reverse();
  // An approved gate stays in the state until the next run commits its task;
  // there is no approval time, so all of them show here.
  const approved = state.gates.filter((g) => g.approved);
  const answeredToday = state.questions
    .flatMap((q) => q.answers.map((a) => ({ key: q.key, answer: parseAnswer(a) })))
    .filter((item) => item.answer && item.answer.time.startsWith(today()))
    .reverse();

  return (
    <div className="view inbox">
      <Card title={`Waiting for you (${gates.length + questions.length})`}>
        {gates.length + questions.length === 0 && <p className="sub">Nothing waits for you.</p>}
        <ul className="rows inbox-list" data-testid="inbox">
          {gates.map((gate) => (
            <GateItem key={gate.key} gate={gate} maintainer={maintainer} repo={state.repo} />
          ))}
          {questions.map((q) => (
            <QuestionItem key={q.key} question={q} maintainer={maintainer} />
          ))}
        </ul>
      </Card>
      <Card title="Done today">
        {approved.length + answeredToday.length === 0 && <p className="sub">Nothing yet.</p>}
        <ul className="rows" data-testid="done-today">
          {approved.map((gate) => (
            <li key={gate.key}>
              Gate <b>{gate.key}</b> approved by {gate.approvedBy ?? 'someone'}; the next run commits it.
            </li>
          ))}
          {answeredToday.map((item, i) => (
            <li key={i}>
              <b>{item.key}</b> answered by {item.answer!.by} at {item.answer!.time.slice(11)}: {item.answer!.text}
            </li>
          ))}
        </ul>
      </Card>
    </div>
  );
}
