// Shared setup of the end-to-end tests: the board server's environment with
// the stub relay, the stub's files, and helpers to change the stub state,
// read the relay calls and log in.
import { execFileSync } from 'node:child_process';
import { appendFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import bcrypt from 'bcryptjs';
import { expect } from '@playwright/test';
import type { Page } from '@playwright/test';
import { baseState, specFiles } from './fixtures.ts';

export const E2E_PORT = 4317;
export const PASSWORD = 'board-e2e-password';
const dir = join(tmpdir(), 'relay-board-e2e');
export const STATE_FILE = join(dir, 'state.json');
export const CALLS_FILE = join(dir, 'calls.jsonl');
const STUB = fileURLToPath(new URL('../src/server/testdata/relay-stub.mjs', import.meta.url));

/** Environment of the board server: password login, ann maintainer, vic viewer, the stub as relay. */
export function serverEnv(): Record<string, string> {
  // Playwright loads this config in every worker too; only the main process
  // (which starts the server) prepares the files.
  if (process.env.TEST_WORKER_INDEX === undefined) {
    createRepo();
    writeFileSync(STATE_FILE, JSON.stringify(baseState()));
  }
  const hash = bcrypt.hashSync(PASSWORD, 4);
  return {
    RELAY_BOARD_AUTH: 'password',
    RELAY_BOARD_USERS: `ann:${hash},vic:${hash}`,
    RELAY_BOARD_SECRET: 'e2e-secret-e2e-secret-e2e-secret-e2e',
    RELAY_BOARD_MAINTAINERS: 'ann',
    RELAY_BOARD_PORT: String(E2E_PORT),
    RELAY_BOARD_REFRESH: '2',
    RELAY_REPO: join(dir, 'repo'),
    RELAY_CMD: `${process.execPath} ${STUB}`,
    RELAY_STUB_STATE: STATE_FILE,
    RELAY_STUB_CALLS: CALLS_FILE,
    PATH: process.env.PATH ?? '',
  };
}

/** A git repository with the fixture specs on main (GET /api/spec reads them with git show). */
function createRepo(): void {
  const repo = join(dir, 'repo');
  rmSync(repo, { recursive: true, force: true });
  mkdirSync(join(repo, '.relay'), { recursive: true });
  mkdirSync(join(repo, 'docs', 'specs'), { recursive: true });
  for (const [name, text] of Object.entries(specFiles())) writeFileSync(join(repo, 'docs', 'specs', name), text);
  const git = (...args: string[]) => execFileSync('git', ['-C', repo, ...args], { stdio: 'pipe' });
  git('init', '-q', '-b', 'main');
  const as = ['-c', 'user.name=e2e', '-c', 'user.email=e2e@example.com'];
  git(...as, 'add', '-A');
  git(...as, 'commit', '-q', '-m', 'specs');
  // One commit per finished task of spec 050, for the diffs in Results.
  mkdirSync(join(repo, 'src'), { recursive: true });
  for (let task = 1; task <= 3; task++) {
    writeFileSync(join(repo, 'src', 'checkout.ts'), Array.from({ length: task * 3 }, (_, i) => `export const step${i} = ${i};`).join('\n') + '\n');
    git(...as, 'add', '-A');
    git(...as, 'commit', '-q', '-m', `feat: Checkout step ${task} (spec 050, task ${task})`);
  }
  // A commit on another branch: it exists, but relay state does not list it.
  git('checkout', '-q', '-b', 'side');
  writeFileSync(join(repo, 'side.txt'), 'not on the integration branch\n');
  git(...as, 'add', '-A');
  git(...as, 'commit', '-q', '-m', 'side');
  writeFileSync(join(dir, 'side-sha.txt'), String(execFileSync('git', ['-C', repo, 'rev-parse', 'HEAD'], { encoding: 'utf8' })).trim());
  git('checkout', '-q', 'main');
}

/** A commit that exists in the repository but not in the state. */
export function sideCommit(): string {
  return readFileSync(join(dir, 'side-sha.txt'), 'utf8').trim();
}

/** The commits of the fixture repository as relay state lists them, newest first. */
export function repoCommits() {
  const out = execFileSync('git', ['-C', join(dir, 'repo'), 'log', '--format=%H|%h|%aI|%s'], { encoding: 'utf8' });
  return out
    .trim()
    .split('\n')
    .map((line) => {
      const [sha = '', short = '', date = '', subject = ''] = line.split('|');
      const m = /\(spec (\d{3}), task (\d+)/.exec(subject);
      return { sha, short, date, subject, spec: m ? m[1]! : null, task: m ? Number(m[2]) : null };
    });
}

/** Puts a state into the stub (base state plus changes) and forgets earlier calls. */
export function setState(change: (state: ReturnType<typeof baseState>) => void = () => undefined): void {
  const state = baseState();
  state.commits = repoCommits();
  change(state);
  writeFileSync(STATE_FILE, JSON.stringify(state));
  if (existsSync(CALLS_FILE)) rmSync(CALLS_FILE);
  appendFileSync(CALLS_FILE, '');
}

/** The relay commands the board ran since the last setState(), without the state reads. */
export function actionCalls(): string[][] {
  if (!existsSync(CALLS_FILE)) return [];
  return readFileSync(CALLS_FILE, 'utf8')
    .split('\n')
    .filter(Boolean)
    .map((line) => JSON.parse(line) as string[])
    .filter((args) => args[0] !== 'state');
}

export async function login(page: Page, name: 'ann' | 'vic'): Promise<void> {
  await page.goto('/login');
  await page.getByLabel('Name').fill(name);
  await page.getByLabel('Password').fill(PASSWORD);
  await page.getByRole('button', { name: 'Log in' }).click();
  await expect(page.getByTestId('me')).toContainText(name);
}
