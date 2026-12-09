// Tests for the state service with the stub relay: last good state on
// failure, one relay call at a time, listeners on change.
import { afterEach, describe, expect, it } from 'vitest';
import { existsSync, mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { RelayRunner } from './relay.ts';
import { StateService, isStateFile, maskCredentials, parseState } from './state.ts';
import { STUB, createStubFiles } from './testdata/stub.ts';

const services: StateService[] = [];
afterEach(() => {
  for (const s of services.splice(0)) s.stop();
  delete process.env.RELAY_STUB_DELAY_MS;
});

function service(dir: string, runner = new RelayRunner({ command: [process.execPath, STUB], cwd: dir })): StateService {
  const s = new StateService({ runner, repo: dir, refreshSeconds: 60, watchFiles: false });
  services.push(s);
  return s;
}

describe('StateService', () => {
  it('reads the state and keeps the last good one with an error note when a call fails', async () => {
    const stub = createStubFiles({ repo: 'demo', branch: 'mvp' });
    const s = service(stub.dir);
    await s.refresh();
    expect(s.current().state).toEqual({ repo: 'demo', branch: 'mvp' });
    expect(s.current().error).toBeNull();
    const updated = s.current().updated;
    expect(updated).not.toBeNull();

    stub.setState('FAIL');
    await s.refresh();
    expect(s.current().state).toEqual({ repo: 'demo', branch: 'mvp' });
    expect(s.current().error).toMatch(/exit code 1.*stub: relay state failed/s);
    expect(s.current().updated).toBe(updated);

    stub.setState({ repo: 'demo', branch: 'next' });
    await s.refresh();
    expect(s.current()).toMatchObject({ state: { branch: 'next' }, error: null });
  });

  it('never runs two relay calls at once', async () => {
    const stub = createStubFiles();
    process.env.RELAY_STUB_DELAY_MS = '80';
    // The board has one runner for the state and the actions.
    const runner = new RelayRunner({ command: [process.execPath, STUB], cwd: stub.dir });
    const s = service(stub.dir, runner);
    // Several refreshes at once share one process; other calls on the runner queue up.
    await Promise.all([s.refresh(), s.refresh(), s.refresh(), runner.call(['state', '-Json']), runner.call(['state', '-Json'])]);
    expect(existsSync(stub.maxFile) ? Number(readFileSync(stub.maxFile, 'utf8')) : 0).toBe(1);
    const calls = readFileSync(stub.callsFile, 'utf8').trim().split('\n');
    // The service ran at most twice (once, plus once more for the calls that came in while it ran).
    expect(calls.length).toBeLessThanOrEqual(4);
  });

  it('tells listeners about a change, not about the same state again', async () => {
    const stub = createStubFiles({ n: 1, generated: 'a' });
    const s = service(stub.dir);
    const seen: unknown[] = [];
    s.subscribe((snap) => seen.push(snap.state));
    await s.refresh();
    stub.setState({ n: 1, generated: 'b' });
    await s.refresh();
    stub.setState({ n: 2, generated: 'c' });
    await s.refresh();
    expect(seen).toEqual([{ n: 1, generated: 'a' }, { n: 2, generated: 'c' }]);
  });

  it('reads again when a file under .relay/ changes', async () => {
    const stub = createStubFiles({ n: 1 });
    mkdirSync(join(stub.dir, '.relay'));
    const runner = new RelayRunner({ command: [process.execPath, STUB], cwd: stub.dir });
    const s = new StateService({ runner, repo: stub.dir, refreshSeconds: 60, debounceMs: 50 });
    services.push(s);
    const changed = new Promise<unknown>((resolve) => s.subscribe((snap) => (snap.state as { n: number }).n === 2 && resolve(snap.state)));
    s.start();
    await s.refresh();
    stub.setState({ n: 2 });
    writeFileSync(join(stub.dir, '.relay', 'STOP'), '{}');
    expect(await changed).toEqual({ n: 2 });
  });

  it('only files that make up relay state count, not logs', () => {
    for (const name of ['STOP', 'queue.json', 'gates.json', 'approvals.json', 'answers.json', 'autopilot-mvp.lock']) {
      expect(isStateFile(name)).toBe(true);
    }
    for (const name of ['logs/tools.jsonl', 'feedback.md', 'dashboard.html', 'board/audit.jsonl', 'queue.json.tmp']) {
      expect(isStateFile(name)).toBe(false);
    }
  });

  it('masks credentials in URLs', () => {
    expect(maskCredentials('fatal: https://bob:ghp_secret@github.com/a/b failed')).toBe('fatal: https://***@github.com/a/b failed');
  });

  it('parses JSON with stray lines before it', () => {
    expect(parseState('warning: x\n{"a":1}\n')).toEqual({ a: 1 });
    expect(() => parseState('nothing')).toThrow(/no JSON/);
  });
});
