// Tests for the actions API with the stub relay: arguments with -By, refused
// input without a call, an audit line for every action.
import { afterEach, describe, expect, it } from 'vitest';
import { existsSync, readFileSync } from 'node:fs';
import { join } from 'node:path';
import { createApp } from './app.ts';
import { loadConfig } from './config.ts';
import { RelayRunner } from './relay.ts';
import { StateService } from './state.ts';
import { STUB, createStubFiles } from './testdata/stub.ts';

const services: StateService[] = [];
afterEach(() => {
  for (const s of services.splice(0)) s.stop();
  delete process.env.RELAY_STUB_EXIT;
});

function setup(initialState: unknown = { locks: [] }) {
  const stub = createStubFiles(initialState);
  const config = loadConfig({
    RELAY_BOARD_AUTH: 'proxy',
    RELAY_BOARD_TRUSTED_PROXY: '10.0.0.5',
    RELAY_BOARD_MAINTAINERS: 'ann@example.com',
    RELAY_REPO: stub.dir,
  });
  const runner = new RelayRunner({ command: [process.execPath, STUB], cwd: stub.dir });
  const state = new StateService({ runner, repo: stub.dir, refreshSeconds: 60, watchFiles: false });
  services.push(state);
  const app = createApp({ config, state, actions: { runner, state, repo: stub.dir }, remoteAddress: () => '10.0.0.5' });
  const calls = () =>
    existsSync(stub.callsFile)
      ? readFileSync(stub.callsFile, 'utf8').trim().split('\n').filter(Boolean).map((l) => JSON.parse(l) as string[])
      : [];
  const actionCalls = () => calls().filter((args) => args[0] !== 'state');
  const audit = () => {
    const file = join(stub.dir, '.relay', 'board', 'audit.jsonl');
    return existsSync(file) ? readFileSync(file, 'utf8').trim().split('\n').map((l) => JSON.parse(l)) : [];
  };
  const post = (name: string, body?: unknown) =>
    app.request(`/api/actions/${name}`, {
      method: 'POST',
      headers: { 'X-Forwarded-Email': 'ann@example.com', Origin: 'http://localhost', 'Content-Type': 'application/json' },
      body: body === undefined ? undefined : JSON.stringify(body),
    });
  return { stub, state, app, post, actionCalls, audit };
}

const BY = '-By:ann@example.com';

describe('actions', () => {
  it('calls relay with the expected arguments including -By', async () => {
    const { post, actionCalls } = setup();
    const cases: [string, unknown, string[]][] = [
      ['queue-add', { specs: ['004', '007'], branch: 'mvp' }, ['queue', 'add', '-Second:004,007', '-Branch:mvp', BY]],
      ['stop', undefined, ['stop', BY]],
      ['stop-clear', undefined, ['stop', '-Clear', BY]],
      ['gate-approve', { specTask: '004-t2' }, ['approve', '004-t2', BY]],
      ['question-answer', { specTask: '004-t2', text: '-use "port" 9090 & more' }, ['answer', '004-t2', '-Second:-use "port" 9090 & more', BY]],
      ['question-accept', { specTask: '004-t2' }, ['answer', '004-t2', '-Second:Recommendation accepted', BY]],
      ['spec-approve', { spec: '007', decision: 'All open questions with their recommendation' }, ['spec-approve', '007', '-Decision:All open questions with their recommendation', BY]],
    ];
    for (const [name, body, expected] of cases) {
      const res = await post(name, body);
      expect(res.status, name).toBe(200);
      const json = (await res.json()) as { ok: boolean; output: string };
      expect(json.ok).toBe(true);
      expect(json.output).toMatch(/stub ran/);
      expect(actionCalls().at(-1), name).toEqual(expected);
    }
  });

  it('refuses invalid input with 400 and makes no call', async () => {
    const { post, actionCalls, audit } = setup();
    const bad: [string, unknown][] = [
      ['queue-add', { specs: ['004'], branch: '../x' }],
      ['queue-add', { specs: ['004'], branch: '--force' }],
      ['queue-add', { specs: ['004;rm'], branch: 'mvp' }],
      ['gate-approve', { specTask: '004;rm' }],
      ['gate-approve', { specTask: '../x' }],
      ['question-answer', { specTask: '004-t2', text: '' }],
      ['question-answer', { specTask: '004-t2', text: 'x'.repeat(2001) }],
      ['spec-approve', { spec: '4', decision: 'x' }],
      ['spec-approve', { spec: '004' }],
      ['question-answer', { specTask: '004-t2', text: 'a\u0000b' }],
      ['queue-add', { specs: ['004', 5], branch: 'mvp' }],
    ];
    for (const [name, body] of bad) {
      expect((await post(name, body)).status, JSON.stringify(body)).toBe(400);
    }
    expect((await post('rm-rf', {})).status).toBe(404);
    expect(actionCalls()).toEqual([]);
    expect(audit().length).toBe(bad.length + 1);
    expect(audit()[0]).toMatchObject({ person: 'ann@example.com', action: 'queue-add', result: { refused: expect.any(String) } });
  });

  it('writes an audit line for every action, also a failed one', async () => {
    const { post, audit } = setup();
    process.env.RELAY_STUB_EXIT = '1';
    const res = await post('gate-approve', { specTask: '004-t2' });
    expect(res.status).toBe(422);
    expect(await res.json()).toMatchObject({ ok: false, code: 1 });
    const lines = audit();
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatchObject({ person: 'ann@example.com', action: 'gate-approve', args: ['approve', '004-t2', BY], result: { code: 1 } });
    expect(lines[0].time).toMatch(/^\d{4}-\d{2}-\d{2}T/);
  });

  it('starts run-now in the background and refuses it while a run holds the lock', async () => {
    const { stub, state, post, actionCalls } = setup({ locks: [] });
    await state.refresh();
    const res = await post('run-now');
    expect(res.status).toBe(202);
    await new Promise((resolve) => setTimeout(resolve, 300));
    expect(actionCalls()).toContainEqual(['queue', 'run', BY]);

    stub.setState({ locks: [{ branch: 'mvp', pid: 1 }] });
    await state.refresh();
    expect((await post('run-now')).status).toBe(409);
  });

  it('keeps viewers and foreign pages out', async () => {
    const { app, actionCalls } = setup();
    const viewer = await app.request('/api/actions/stop', { method: 'POST', headers: { 'X-Forwarded-Email': 'vic@example.com', Origin: 'http://localhost' } });
    expect(viewer.status).toBe(403);
    const foreign = await app.request('/api/actions/stop', { method: 'POST', headers: { 'X-Forwarded-Email': 'ann@example.com', Origin: 'https://evil.example' } });
    expect(foreign.status).toBe(403);
    expect(actionCalls()).toEqual([]);
  });

  it('refreshes the state after an action', async () => {
    const { stub, state, post } = setup({ v: 1 });
    await state.refresh();
    stub.setState({ v: 2 });
    await post('stop');
    // No refresh() here: the action itself makes the board read again.
    for (let i = 0; i < 50 && (state.current().state as { v: number }).v !== 2; i++) {
      await new Promise((resolve) => setTimeout(resolve, 20));
    }
    expect(state.current().state).toMatchObject({ v: 2 });
  });
});
