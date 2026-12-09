// Shared setup of the end-to-end tests: the board server's environment with
// the stub relay, the stub's files, and helpers to change the stub state,
// read the relay calls and log in.
import { appendFileSync, existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import bcrypt from 'bcryptjs';
import { expect } from '@playwright/test';
import type { Page } from '@playwright/test';
import { baseState } from './fixtures.ts';

export const E2E_PORT = 4317;
export const PASSWORD = 'board-e2e-password';
const dir = join(tmpdir(), 'relay-board-e2e');
export const STATE_FILE = join(dir, 'state.json');
export const CALLS_FILE = join(dir, 'calls.jsonl');
const STUB = fileURLToPath(new URL('../src/server/testdata/relay-stub.mjs', import.meta.url));

/** Environment of the board server: password login, ann maintainer, vic viewer, the stub as relay. */
export function serverEnv(): Record<string, string> {
  mkdirSync(join(dir, 'repo', '.relay'), { recursive: true });
  writeFileSync(STATE_FILE, JSON.stringify(baseState()));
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

/** Puts a state into the stub (base state plus changes) and forgets earlier calls. */
export function setState(change: (state: ReturnType<typeof baseState>) => void = () => undefined): void {
  const state = baseState();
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
