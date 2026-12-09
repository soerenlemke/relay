// Helpers for tests that run relay-stub.mjs instead of relay.
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export const STUB = fileURLToPath(new URL('./relay-stub.mjs', import.meta.url));

export interface StubFiles {
  dir: string;
  stateFile: string;
  callsFile: string;
  maxFile: string;
  setState: (value: unknown) => void;
}

/** A temp folder with the stub's files, and the environment that points the stub to them. */
export function createStubFiles(initial: unknown = { repo: 'demo', specs: [] }): StubFiles {
  const dir = mkdtempSync(join(tmpdir(), 'relay-board-'));
  const stateFile = join(dir, 'state.json');
  const callsFile = join(dir, 'calls.jsonl');
  const maxFile = join(dir, 'max.txt');
  const setState = (value: unknown) => writeFileSync(stateFile, typeof value === 'string' ? value : JSON.stringify(value));
  setState(initial);
  process.env.RELAY_STUB_STATE = stateFile;
  process.env.RELAY_STUB_CALLS = callsFile;
  process.env.RELAY_STUB_MAX = maxFile;
  process.env.RELAY_STUB_RUNNING = join(dir, 'running');
  return { dir, stateFile, callsFile, maxFile, setState };
}
