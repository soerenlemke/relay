// Small building blocks for the views: a button that asks before it acts,
// and the line that shows what an action answered.

import { useState } from 'react';
import type { ReactNode } from 'react';
import { postAction } from './api.ts';
import type { ActionResult } from './api.ts';

export interface ActionButtonProps {
  label: string;
  action: string;
  body?: Record<string, unknown>;
  /** Asks this question first; the action runs only after "Yes". */
  confirm?: string;
  className?: string;
  disabled?: boolean;
  onDone?: (result: ActionResult) => void;
  testId?: string;
}

export function ActionButton(props: ActionButtonProps) {
  const [asking, setAsking] = useState(false);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<ActionResult | null>(null);

  const run = async () => {
    setAsking(false);
    setBusy(true);
    const answer = await postAction(props.action, props.body);
    setBusy(false);
    setResult(answer);
    props.onDone?.(answer);
  };

  if (asking) {
    return (
      <span className="confirm" role="group" aria-label={props.confirm}>
        <span>{props.confirm}</span>
        <button type="button" className={props.className ?? 'primary'} onClick={() => void run()}>
          Yes, {props.label.toLowerCase()}
        </button>
        <button type="button" onClick={() => setAsking(false)}>
          Cancel
        </button>
      </span>
    );
  }
  return (
    <span className="action">
      <button
        type="button"
        className={props.className}
        disabled={props.disabled || busy}
        data-testid={props.testId}
        onClick={() => (props.confirm ? setAsking(true) : void run())}
      >
        {busy ? `${props.label}...` : props.label}
      </button>
      {result && <ResultLine result={result} />}
    </span>
  );
}

export function ResultLine({ result }: { result: ActionResult }) {
  if (result.ok) return <span className="result ok">Done.</span>;
  return (
    <span className="result bad" role="alert">
      {result.error ?? `Failed (exit code ${result.code ?? '?'})`}
      {result.output ? <pre>{result.output}</pre> : null}
    </span>
  );
}

export function Card({ title, children, className }: { title?: ReactNode; children: ReactNode; className?: string }) {
  return (
    <section className={`card ${className ?? ''}`}>
      {title ? <h2>{title}</h2> : null}
      {children}
    </section>
  );
}
