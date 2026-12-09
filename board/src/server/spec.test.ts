// GET /api/spec/<NNN> against a real git repository with a main branch.
import { afterEach, describe, expect, it } from 'vitest';
import { execFileSync } from 'node:child_process';
import { mkdirSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { createApp } from './app.ts';
import { loadConfig } from './config.ts';
import { RelayRunner } from './relay.ts';
import { StateService } from './state.ts';
import { STUB, createStubFiles } from './testdata/stub.ts';

const services: StateService[] = [];
afterEach(() => {
  for (const s of services.splice(0)) s.stop();
});

function git(repo: string, ...args: string[]) {
  execFileSync('git', ['-C', repo, ...args], { stdio: 'pipe' });
}

async function setup() {
  const stub = createStubFiles({ mainBranch: 'main', specs: [{ number: '007', name: '007-demo' }, { number: '008', name: '008-elsewhere' }, { number: '009', name: '../../etc/passwd' }] });
  const repo = join(stub.dir, 'repo');
  mkdirSync(join(repo, 'docs', 'specs'), { recursive: true });
  git(repo, 'init', '-q', '-b', 'main');
  git(repo, 'config', 'user.email', 't@example.com');
  git(repo, 'config', 'user.name', 't');
  writeFileSync(join(repo, 'docs', 'specs', '007-demo.md'), '# 007 - Demo\n\n**Status:** draft\n');
  git(repo, 'add', '-A');
  git(repo, 'commit', '-q', '-m', 'spec');
  // A change only in the working tree is not what the view shows.
  writeFileSync(join(repo, 'docs', 'specs', '007-demo.md'), 'changed, not committed\n');
  const config = loadConfig({ RELAY_BOARD_AUTH: 'proxy', RELAY_BOARD_TRUSTED_PROXY: '10.0.0.5', RELAY_REPO: repo });
  const runner = new RelayRunner({ command: [process.execPath, STUB], cwd: repo });
  const state = new StateService({ runner, repo, refreshSeconds: 60, watchFiles: false });
  services.push(state);
  await state.refresh();
  const app = createApp({ config, state, remoteAddress: () => '10.0.0.5' });
  const get = (path: string) => app.request(path, { headers: { 'X-Forwarded-Email': 'vic@example.com' } });
  return { get, app };
}

describe('GET /api/spec/<NNN>', () => {
  it('returns the spec text from the main branch', async () => {
    const { get } = await setup();
    const res = await get('/api/spec/007');
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ number: '007', name: '007-demo', ref: 'main', text: '# 007 - Demo\n\n**Status:** draft\n' });
  });

  it('refuses unknown, malformed and badly named specs', async () => {
    const { get, app } = await setup();
    expect((await get('/api/spec/999')).status).toBe(404);
    expect((await get('/api/spec/008')).status).toBe(404);
    expect((await get('/api/spec/009')).status).toBe(404);
    expect((await get('/api/spec/7')).status).toBe(400);
    expect((await get('/api/spec/..%2F..')).status).toBe(400);
    expect((await app.request('/api/spec/007')).status).toBe(401);
  });
});
