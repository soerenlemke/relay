// GET /api/diff/<sha> and the checklist against a real git repository.
import { afterEach, describe, expect, it } from 'vitest';
import { execFileSync } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { createApp } from './app.ts';
import { loadConfig } from './config.ts';
import { gitShowCommit, knownCommit } from './diff.ts';
import { RelayRunner } from './relay.ts';
import { StateService } from './state.ts';
import { STUB, createStubFiles } from './testdata/stub.ts';

const services: StateService[] = [];
afterEach(() => {
  for (const s of services.splice(0)) s.stop();
});

function git(repo: string, ...args: string[]): string {
  return execFileSync('git', ['-C', repo, '-c', 'user.name=t', '-c', 'user.email=t@example.com', ...args], { encoding: 'utf8' }).trim();
}

async function setup() {
  const stub = createStubFiles({});
  const repo = join(stub.dir, 'repo');
  mkdirSync(repo, { recursive: true });
  git(repo, 'init', '-q', '-b', 'main');
  writeFileSync(join(repo, 'a.txt'), 'one\n');
  git(repo, 'add', '-A');
  git(repo, 'commit', '-q', '-m', 'feat: A (spec 004, task 1)');
  const listed = git(repo, 'rev-parse', 'HEAD');
  writeFileSync(join(repo, 'a.txt'), 'two\n');
  writeFileSync(join(repo, 'b.txt'), 'new\n');
  git(repo, 'add', '-A');
  git(repo, 'commit', '-q', '-m', 'feat: B (spec 004, task 2)');
  const second = git(repo, 'rev-parse', 'HEAD');
  writeFileSync(join(repo, 'big.txt'), 'x'.repeat(1200) + '\n'.repeat(1) + 'y\n'.repeat(700_000));
  git(repo, 'add', '-A');
  git(repo, 'commit', '-q', '-m', 'big');
  const big = git(repo, 'rev-parse', 'HEAD');
  const unlisted = git(repo, 'rev-parse', 'HEAD~1');
  stub.setState({ commits: [{ sha: listed, short: listed.slice(0, 7) }, { sha: big, short: big.slice(0, 7) }] });
  const config = loadConfig({ RELAY_BOARD_AUTH: 'proxy', RELAY_BOARD_TRUSTED_PROXY: '10.0.0.5', RELAY_BOARD_MAINTAINERS: 'ann@example.com', RELAY_REPO: repo });
  const runner = new RelayRunner({ command: [process.execPath, STUB], cwd: repo });
  const state = new StateService({ runner, repo, refreshSeconds: 60, watchFiles: false });
  services.push(state);
  await state.refresh();
  const app = createApp({ config, state, remoteAddress: () => '10.0.0.5' });
  const as = (email: string) => ({ 'X-Forwarded-Email': email, Origin: 'http://localhost', 'Content-Type': 'application/json' });
  return { app, repo, listed, second, big, unlisted, as };
}

describe('GET /api/diff/<sha>', () => {
  it('shows a listed commit with its files', async () => {
    const { app, listed, as } = await setup();
    const res = await app.request(`/api/diff/${listed.slice(0, 7)}`, { headers: as('vic@example.com') });
    expect(res.status).toBe(200);
    const json = (await res.json()) as { sha: string; text: string; truncated: boolean };
    expect(json.sha).toBe(listed);
    expect(json.text).toContain('feat: A (spec 004, task 1)');
    expect(json.text).toContain('diff --git a/a.txt b/a.txt');
    expect(json.truncated).toBe(false);
  });

  it('gives 404 for a commit that is not in the state and for other refs', async () => {
    const { app, second, as } = await setup();
    for (const ref of [second, second.slice(0, 7), 'HEAD', 'main', '--output=x', 'abc']) {
      expect((await app.request(`/api/diff/${encodeURIComponent(ref)}`, { headers: as('vic@example.com') })).status, ref).toBe(404);
    }
  });

  it('cuts a diff at 1 MB', async () => {
    const { repo, big } = await setup();
    const result = await gitShowCommit(repo, big);
    expect(result.truncated).toBe(true);
    expect(Buffer.byteLength(result.text)).toBeLessThanOrEqual(1024 * 1024);
    const small = await gitShowCommit(repo, big, 100);
    expect(small.text.length).toBeLessThanOrEqual(100);
  });

  it('knows commits only by a full id from the state', () => {
    const sha = 'a'.repeat(40);
    expect(knownCommit({ commits: [{ sha }] }, 'aaaaaaa')).toBe(sha);
    expect(knownCommit({ commits: [{ sha }] }, 'aaaaaa')).toBeNull();
    expect(knownCommit({ commits: [{ sha: 'HEAD' }] }, 'HEAD')).toBeNull();
    expect(knownCommit(null, sha)).toBeNull();
  });
});

describe('checks', () => {
  it('stores a tick with person and time; viewers may not tick', async () => {
    const { app, as } = await setup();
    const body = JSON.stringify({ spec: '004', task: 1, item: 1, checked: true, text: 'try it' });
    expect((await app.request('/api/checks', { method: 'POST', headers: as('vic@example.com'), body })).status).toBe(403);
    const res = await app.request('/api/checks', { method: 'POST', headers: as('ann@example.com'), body });
    expect(res.status).toBe(200);
    const all = (await (await app.request('/api/checks', { headers: as('vic@example.com') })).json()) as Record<string, { checked: boolean; by: string; time: string }>;
    expect(all['004-t1#1']).toMatchObject({ checked: true, by: 'ann@example.com', text: 'try it' });
    const bad = JSON.stringify({ spec: '../x', task: 1, item: 1, checked: true });
    expect((await app.request('/api/checks', { method: 'POST', headers: as('ann@example.com'), body: bad })).status).toBe(400);
  });
});
