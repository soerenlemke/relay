// Starts main.ts as a process: without a login mode it must exit with a
// message for people instead of listening.
import { describe, expect, it } from 'vitest';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const main = fileURLToPath(new URL('./main.ts', import.meta.url));

function run(env: Record<string, string>) {
  const clean = Object.fromEntries(Object.entries(process.env).filter(([key]) => !key.startsWith('RELAY_')));
  return spawnSync(process.execPath, [main], { env: { ...clean, ...env }, encoding: 'utf8', timeout: 20_000 });
}

describe('main', () => {
  it('exits with a clear message without RELAY_BOARD_AUTH', () => {
    const result = run({});
    expect(result.status).toBe(1);
    expect(result.stderr).toMatch(/RELAY_BOARD_AUTH is not set/);
  });

  it('exits with a clear message in proxy mode without a trusted proxy', () => {
    const result = run({ RELAY_BOARD_AUTH: 'proxy' });
    expect(result.status).toBe(1);
    expect(result.stderr).toMatch(/RELAY_BOARD_TRUSTED_PROXY/);
  });
});
