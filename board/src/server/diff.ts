// GET /api/diff/<sha>: `git show --stat --patch` of one commit, only for
// commits that relay state lists for the integration branch (no other refs),
// and at most 1 MB (longer diffs are cut and marked as cut).

import { spawn } from 'node:child_process';
import type { Hono } from 'hono';
import type { BoardEnv } from './app.ts';
import type { StateService } from './state.ts';

export interface DiffDeps {
  state: StateService;
  repo: string;
}

export const MAX_DIFF_BYTES = 1024 * 1024;

export interface DiffResult {
  ok: boolean;
  text: string;
  truncated: boolean;
}

/** git show of a full commit id, stopping after maxBytes. */
export function gitShowCommit(repo: string, sha: string, maxBytes = MAX_DIFF_BYTES): Promise<DiffResult> {
  return new Promise((resolve) => {
    const child = spawn(
      'git',
      ['-C', repo, 'show', '--stat', '--patch', '--no-color', '--no-ext-diff', '--no-textconv', '--format=fuller', sha],
      { shell: false },
    );
    // A diff that takes this long is not worth waiting for.
    const timer = setTimeout(() => child.kill(), 20_000);
    const chunks: Buffer[] = [];
    let size = 0;
    let truncated = false;
    child.stdout.on('data', (chunk: Buffer) => {
      if (truncated) return;
      if (size + chunk.length > maxBytes) {
        chunks.push(chunk.subarray(0, maxBytes - size));
        size = maxBytes;
        truncated = true;
        child.kill();
        return;
      }
      chunks.push(chunk);
      size += chunk.length;
    });
    child.on('error', () => {
      clearTimeout(timer);
      resolve({ ok: false, text: '', truncated: false });
    });
    child.on('close', (code) => {
      clearTimeout(timer);
      // A cut multi-byte character at the end becomes a replacement character.
      resolve({ ok: truncated || code === 0, text: Buffer.concat(chunks).toString('utf8'), truncated });
    });
  });
}

interface StateWithCommits {
  commits?: { sha?: string; short?: string }[];
}

/** The full commit id when relay state lists the commit, else null. */
export function knownCommit(state: unknown, sha: string): string | null {
  if (!/^[0-9a-f]{7,40}$/.test(sha)) return null;
  const commits = (state as StateWithCommits | null)?.commits ?? [];
  const match = commits.find((c) => typeof c.sha === 'string' && /^[0-9a-f]{40}$/.test(c.sha) && (c.sha === sha || (sha.length >= 7 && c.sha.startsWith(sha))));
  return match?.sha ?? null;
}

export function registerDiff(app: Hono<BoardEnv>, deps: DiffDeps): void {
  app.get('/api/diff/:sha', async (c) => {
    const sha = knownCommit(deps.state.current().state, c.req.param('sha'));
    if (!sha) return c.json({ error: 'Not a commit of the integration branch that the board knows.' }, 404);
    const result = await gitShowCommit(deps.repo, sha);
    if (!result.ok) return c.json({ error: 'git show failed.' }, 500);
    return c.json({ sha, text: result.text, truncated: result.truncated });
  });
}
