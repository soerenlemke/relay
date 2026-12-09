// Tests for /api/state and the Server-Sent Events stream: two clients both
// get a new state when the stub's output changes.
import { afterEach, describe, expect, it } from 'vitest';
import { createApp } from './app.ts';
import { loadConfig } from './config.ts';
import { RelayRunner } from './relay.ts';
import { StateService } from './state.ts';
import { STUB, createStubFiles } from './testdata/stub.ts';

const services: StateService[] = [];
afterEach(() => {
  for (const s of services.splice(0)) s.stop();
});

function setup(initial: unknown) {
  const stub = createStubFiles(initial);
  const config = loadConfig({ RELAY_BOARD_AUTH: 'proxy', RELAY_BOARD_TRUSTED_PROXY: '10.0.0.5', RELAY_REPO: stub.dir });
  const runner = new RelayRunner({ command: [process.execPath, STUB], cwd: stub.dir });
  const state = new StateService({ runner, repo: stub.dir, refreshSeconds: 60, watchFiles: false });
  services.push(state);
  const app = createApp({ config, state, remoteAddress: () => '10.0.0.5' });
  return { stub, state, app };
}

const headers = { 'X-Forwarded-Email': 'viewer@example.com' };

/** Reads SSE "state" events from a response body. */
function eventReader(res: Response) {
  const reader = res.body!.getReader();
  const decoder = new TextDecoder();
  let buffer = '';
  return {
    async next(): Promise<{ state: unknown; error: string | null }> {
      for (;;) {
        const end = buffer.indexOf('\n\n');
        if (end >= 0) {
          const block = buffer.slice(0, end);
          buffer = buffer.slice(end + 2);
          if (!block.includes('event: state')) continue;
          const data = block.split('\n').filter((l) => l.startsWith('data: ')).map((l) => l.slice(6)).join('\n');
          return JSON.parse(data);
        }
        const { value, done } = await reader.read();
        if (done) throw new Error('stream ended');
        buffer += decoder.decode(value, { stream: true });
      }
    },
    cancel: () => reader.cancel(),
  };
}

describe('events', () => {
  it('sends the state on connect and the new state to two clients after a change', async () => {
    const { stub, state, app } = setup({ repo: 'demo', v: 1 });
    await state.refresh();
    const a = eventReader(await app.request('/api/events', { headers }));
    const b = eventReader(await app.request('/api/events', { headers }));
    expect((await a.next()).state).toEqual({ repo: 'demo', v: 1 });
    expect((await b.next()).state).toEqual({ repo: 'demo', v: 1 });

    stub.setState({ repo: 'demo', v: 2 });
    await state.refresh();
    expect((await a.next()).state).toEqual({ repo: 'demo', v: 2 });
    expect((await b.next()).state).toEqual({ repo: 'demo', v: 2 });
    await a.cancel();
    await b.cancel();
  });

  it('answers /api/state with the snapshot, without caching, and only after login', async () => {
    const { state, app } = setup({ repo: 'demo' });
    await state.refresh();
    const res = await app.request('/api/state', { headers });
    expect(res.headers.get('cache-control')).toBe('no-store');
    expect(await res.json()).toMatchObject({ state: { repo: 'demo' }, error: null });
    expect((await app.request('/api/state')).status).toBe(401);
    expect((await app.request('/api/events')).status).toBe(401);
  });
});
