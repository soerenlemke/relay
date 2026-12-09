// One spec: status (live), tasks with their acceptance items, open questions
// with their recommendation and decision, the full text (Markdown without
// raw HTML) and, for a draft, the decision box with "Approve spec".

import { useEffect, useMemo, useState } from 'react';
import { postAction } from './api.ts';
import type { ActionResult } from './api.ts';
import { renderMarkdown } from './markdown.ts';
import type { Me, RelayState } from './types.ts';
import { Card, ResultLine } from './ui.tsx';

export const DEFAULT_DECISION = 'All open questions with their recommendation';

function ApproveBox({ spec }: { spec: string }) {
  const [decision, setDecision] = useState(DEFAULT_DECISION);
  const [asking, setAsking] = useState(false);
  const [result, setResult] = useState<ActionResult | null>(null);
  const approve = async () => {
    setAsking(false);
    setResult(await postAction('spec-approve', { spec, decision }));
  };
  return (
    <Card title="Decide and approve">
      <label className="decision">
        Decision on the open questions
        <textarea value={decision} onChange={(e) => setDecision(e.target.value)} maxLength={2000} data-testid="decision" />
      </label>
      <div className="actions">
        {asking ? (
          <span className="confirm">
            <span>Approve spec {spec} on main with this decision?</span>
            <button type="button" className="primary" onClick={() => void approve()}>
              Yes, approve
            </button>
            <button type="button" onClick={() => setAsking(false)}>
              Cancel
            </button>
          </span>
        ) : (
          <button type="button" className="primary" disabled={!decision.trim()} onClick={() => setAsking(true)}>
            Approve spec
          </button>
        )}
        {result && <ResultLine result={result} />}
      </div>
    </Card>
  );
}

export function SpecDetail({ state, me, number }: { state: RelayState; me: Me; number: string }) {
  const spec = state.specs.find((s) => s.number === number);
  const [text, setText] = useState<string | null>(null);
  const [textError, setTextError] = useState<string | null>(null);
  // Read the text again when the spec changes (e.g. after its approval).
  const version = spec ? `${spec.status}|${spec.done}` : '';
  useEffect(() => {
    let current = true;
    fetch(`/api/spec/${number}`, { credentials: 'same-origin' })
      .then(async (res) => {
        const json = (await res.json()) as { text?: string; error?: string };
        if (!current) return;
        if (res.ok && typeof json.text === 'string') {
          setText(json.text);
          setTextError(null);
        } else setTextError(json.error ?? `Error ${res.status}`);
      })
      .catch((error: Error) => current && setTextError(error.message));
    return () => {
      current = false;
    };
  }, [number, version]);
  const html = useMemo(() => (text === null ? '' : renderMarkdown(text)), [text]);

  if (!spec) {
    return (
      <div className="view">
        <p>
          <a href="#/specs">All specs</a>
        </p>
        <p className="sub">Spec {number} is not in the state.</p>
      </div>
    );
  }
  const draft = spec.group === 'draft';
  return (
    <div className="view spec-detail">
      <p>
        <a href="#/specs">All specs</a>
      </p>
      <Card>
        <h1 className="spec-heading">{spec.title}</h1>
        <p className="status" data-testid="spec-status">
          <b>Status:</b> {spec.status || 'none'}
        </p>
        <p className="sub">
          {spec.done}/{spec.total} tasks done{spec.next ? ` · next: ${spec.next}` : ''}
        </p>
      </Card>

      {draft && me.role === 'maintainer' && <ApproveBox spec={spec.number} />}

      <Card title="Open questions">
        {spec.questions.length === 0 && <p className="sub">None.</p>}
        <ul className="rows" data-testid="spec-questions">
          {spec.questions.map((q) => (
            <li key={q.line} className="question">
              <span className={`badge ${q.decided ? 'ok-badge' : ''}`}>{q.decided ? 'decided' : 'open'}</span>
              <span className="question-text">{q.text}</span>
              {q.recommendation && <span className="sub">Recommendation: {q.recommendation}</span>}
            </li>
          ))}
        </ul>
      </Card>

      <Card title="Tasks">
        <ul className="rows tasks" data-testid="spec-tasks">
          {spec.tasks.map((t) => (
            <li key={t.number} className={t.done ? 'done' : ''}>
              <span className="badge">{t.done ? 'done' : 'open'}</span>
              <b>
                Task {t.number}: {t.title}
              </b>
              {t.model && <span className="sub">model {t.model}</span>}
              <ul className="acceptance">
                {t.acceptance.map((a, i) => (
                  <li key={i}>
                    {a.done ? '[x]' : '[ ]'} {a.manual ? '(manual) ' : ''}
                    {a.text}
                  </li>
                ))}
              </ul>
            </li>
          ))}
        </ul>
      </Card>

      <Card title="Full text">
        {textError && <p className="sub">{textError}</p>}
        {/* markdown-it with html: false: the spec's own HTML is shown as text (see markdown.ts). */}
        {text !== null && <div className="markdown" data-testid="spec-text" dangerouslySetInnerHTML={{ __html: html }} />}
      </Card>
    </div>
  );
}
