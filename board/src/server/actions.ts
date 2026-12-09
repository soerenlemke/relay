// POST /api/actions/<name>: every button on the board is one relay command.
// Inputs are checked, passed as separate arguments (never through a shell)
// in the "-Name:value" form, so a value starting with '-' stays a value, and
// -By is always the logged-in person. Every action, also a refused or failed
// one, gets a line in .relay/board/audit.jsonl, and the state is read again.

import { appendFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import type { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import type { BoardEnv } from './app.ts';
import type { RelayResult, RelayRunner } from './relay.ts';
import type { StateService } from './state.ts';

export interface ActionDeps {
  runner: RelayRunner;
  state: StateService;
  repo: string;
}

export const SPEC = /^\d{3}$/;
export const SPEC_TASK = /^\d{3}-t\d+$/;
const BRANCH = /^[\w./-]+$/;
const MAX_TEXT = 2000;

export class InputError extends Error {}

type Body = Record<string, unknown>;

function str(body: Body, key: string): string {
  const value = body[key];
  if (typeof value !== 'string') throw new InputError(`"${key}" is missing.`);
  return value.trim();
}

function spec(body: Body, key = 'spec'): string {
  const value = str(body, key);
  if (!SPEC.test(value)) throw new InputError(`"${key}" must be a spec number like 004.`);
  return value;
}

function specTask(body: Body): string {
  const value = str(body, 'specTask');
  if (!SPEC_TASK.test(value)) throw new InputError('"specTask" must look like 004-t2.');
  return value;
}

export function checkBranch(value: string): string {
  if (!BRANCH.test(value) || value.includes('..') || value.startsWith('-') || value.startsWith('/') || value.endsWith('/')) {
    throw new InputError('"branch" may hold letters, digits and . _ / - (no "..", not starting with "-").');
  }
  return value;
}

/** Control characters other than line breaks and tabs (a NUL byte cannot even be an argument). */
function hasControlCharacter(value: string): boolean {
  for (let i = 0; i < value.length; i++) {
    const code = value.charCodeAt(i);
    if ((code < 32 && code !== 9 && code !== 10 && code !== 13) || code === 127) return true;
  }
  return false;
}

function text(body: Body, key: string): string {
  const value = str(body, key);
  if (!value) throw new InputError(`"${key}" is empty.`);
  if (value.length > MAX_TEXT) throw new InputError(`"${key}" is longer than ${MAX_TEXT} characters.`);
  if (hasControlCharacter(value)) throw new InputError(`"${key}" contains control characters.`);
  return value;
}

function specList(body: Body): string[] {
  const raw = body.specs;
  const items: unknown[] = Array.isArray(raw) ? raw : typeof raw === 'string' ? raw.split(/[,\s]+/) : [];
  if (items.some((item) => typeof item !== 'string')) throw new InputError('"specs" must be spec numbers like 004, 007.');
  const specs = (items as string[]).map((item) => item.trim()).filter((item) => item !== '');
  if (specs.length === 0 || specs.length > 20 || specs.some((item) => !SPEC.test(item))) {
    throw new InputError('"specs" must be spec numbers like 004, 007.');
  }
  return specs;
}

export const ACCEPTED = 'Recommendation accepted';

/** The relay arguments for an action (without -By), or an InputError. */
export function buildArgs(name: string, body: Body): string[] {
  switch (name) {
    case 'queue-add':
      return ['queue', 'add', `-Second:${specList(body).join(',')}`, `-Branch:${checkBranch(str(body, 'branch'))}`];
    case 'run-now':
      return ['queue', 'run'];
    case 'stop':
      return ['stop'];
    case 'stop-clear':
      return ['stop', '-Clear'];
    case 'gate-approve':
      return ['approve', specTask(body)];
    case 'question-answer':
      return ['answer', specTask(body), `-Second:${text(body, 'text')}`];
    case 'question-accept':
      return ['answer', specTask(body), `-Second:${ACCEPTED}`];
    case 'spec-approve':
      return ['spec-approve', spec(body), `-Decision:${text(body, 'decision')}`];
    default:
      throw new InputError(`Unknown action "${name}".`);
  }
}

/** The last lines of a command's output, for the person who clicked. */
export function lastLines(result: RelayResult, count = 20): string {
  return `${result.stdout}\n${result.stderr}`.trim().split(/\r?\n/).slice(-count).join('\n');
}

function auditPath(repo: string): string {
  return join(repo, '.relay', 'board', 'audit.jsonl');
}

export function appendAudit(repo: string, entry: Record<string, unknown>): void {
  const file = auditPath(repo);
  try {
    mkdirSync(dirname(file), { recursive: true });
    appendFileSync(file, JSON.stringify({ time: new Date().toISOString(), ...entry }) + '\n', 'utf8');
  } catch (error) {
    // A full disk must not take the board down; the log says what was lost.
    console.error(`relay board: could not write the audit log ${file}: ${(error as Error).message}`, entry);
  }
}

/** Input as it came, cut short, for the audit line of a refused action. */
function rawInput(body: Body): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, value] of Object.entries(body).slice(0, 10)) out[key.slice(0, 40)] = JSON.stringify(value)?.slice(0, 200) ?? '';
  return out;
}

export function registerActions(app: Hono<BoardEnv>, deps: ActionDeps): void {
  const limit = bodyLimit({ maxSize: 16 * 1024, onError: (c) => c.json({ error: 'Too large.' }, 413) });

  app.post('/api/actions/:name', limit, async (c) => {
    const person = c.get('person').name;
    const name = c.req.param('name');
    let body: Body = {};
    try {
      const parsed: unknown = await c.req.json();
      if (parsed && typeof parsed === 'object' && !Array.isArray(parsed)) body = parsed as Body;
    } catch {
      // An action without input (stop, run-now) may come without a body.
    }

    let args: string[];
    try {
      args = buildArgs(name, body);
    } catch (error) {
      const message = error instanceof InputError ? error.message : 'Bad input.';
      appendAudit(deps.repo, { person, action: name.slice(0, 40), args: rawInput(body), result: { refused: message } });
      return c.json({ ok: false, error: message }, error instanceof InputError && message.startsWith('Unknown action') ? 404 : 400);
    }
    const fullArgs = [...args, `-By:${person}`];

    if (name === 'run-now') {
      const locks = (deps.state.current().state as { locks?: unknown[] } | null)?.locks;
      if (deps.runner.busy || (Array.isArray(locks) && locks.length > 0)) {
        appendAudit(deps.repo, { person, action: name, args: fullArgs, result: { refused: 'a run is active' } });
        return c.json({ ok: false, error: 'A run is active; it holds the lock. Wait for it to end.' }, 409);
      }
      const started = deps.runner.start(fullArgs, (result) => {
        appendAudit(deps.repo, { person, action: 'run-now finished', args: fullArgs, result: { code: result.code } });
        void deps.state.refresh();
      });
      if (!started) {
        appendAudit(deps.repo, { person, action: name, args: fullArgs, result: { refused: 'a run is active' } });
        return c.json({ ok: false, error: 'A run is active; it holds the lock. Wait for it to end.' }, 409);
      }
      appendAudit(deps.repo, { person, action: name, args: fullArgs, result: { started: true } });
      void deps.state.refresh();
      return c.json({ ok: true, code: 0, output: 'queue run started in the background.' }, 202);
    }

    let result: RelayResult;
    try {
      result = await deps.runner.call(fullArgs);
    } catch (error) {
      appendAudit(deps.repo, { person, action: name, args: fullArgs, result: { error: (error as Error).message } });
      return c.json({ ok: false, error: 'relay could not be started.' }, 500);
    }
    appendAudit(deps.repo, { person, action: name, args: fullArgs, result: { code: result.code } });
    void deps.state.refresh();
    return c.json({ ok: result.code === 0, code: result.code, output: lastLines(result) }, result.code === 0 ? 200 : 422);
  });
}
