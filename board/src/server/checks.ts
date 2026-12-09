// The "Try it" checklist: maintainers tick the manual acceptance items of a
// spec; each tick is stored with the person and the time in
// .relay/board/checks.json (on the server, not in git).
// GET /api/checks returns all ticks, POST /api/checks sets one.

import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import type { Hono } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import type { BoardEnv } from './app.ts';
import { appendAudit } from './actions.ts';

export interface Check {
  checked: boolean;
  by: string;
  time: string;
  /** The item's text when it was ticked, so a changed spec is noticed. */
  text: string;
}

/** "051-t3#1" (spec, task, number of the item in the task) -> tick. */
export type Checks = Record<string, Check>;

export function checksPath(repo: string): string {
  return join(repo, '.relay', 'board', 'checks.json');
}

export function readChecks(repo: string): Checks {
  try {
    const data = JSON.parse(readFileSync(checksPath(repo), 'utf8')) as unknown;
    return data && typeof data === 'object' && !Array.isArray(data) ? (data as Checks) : {};
  } catch {
    return {};
  }
}

function writeChecks(repo: string, checks: Checks): void {
  const file = checksPath(repo);
  mkdirSync(dirname(file), { recursive: true });
  writeFileSync(`${file}.tmp`, JSON.stringify(checks, null, 2));
  renameSync(`${file}.tmp`, file);
}

export function registerChecks(app: Hono<BoardEnv>, repo: string): void {
  app.get('/api/checks', (c) => c.json(readChecks(repo)));

  app.post('/api/checks', bodyLimit({ maxSize: 8 * 1024, onError: (c) => c.json({ error: 'Too large.' }, 413) }), async (c) => {
    const person = c.get('person').name;
    const body = (await c.req.json().catch(() => null)) as Record<string, unknown> | null;
    const spec = typeof body?.spec === 'string' ? body.spec : '';
    const task = typeof body?.task === 'number' ? body.task : NaN;
    const item = typeof body?.item === 'number' ? body.item : NaN;
    const text = typeof body?.text === 'string' ? body.text.slice(0, 500) : '';
    const checked = body?.checked;
    if (!/^\d{3}$/.test(spec) || !Number.isInteger(task) || task < 1 || task > 999 || !Number.isInteger(item) || item < 0 || item > 99 || typeof checked !== 'boolean') {
      return c.json({ error: 'Give spec (004), task (number), item (number), checked (true or false).' }, 400);
    }
    const key = `${spec}-t${task}#${item}`;
    const checks = readChecks(repo);
    checks[key] = { checked, by: person, time: new Date().toISOString(), text };
    writeChecks(repo, checks);
    appendAudit(repo, { person, action: 'manual-check', args: { key, checked }, result: { code: 0 } });
    return c.json({ ok: true, key, check: checks[key] });
  });
}
