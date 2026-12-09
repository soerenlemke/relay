// GET /api/spec/<NNN>: the text of a spec from the main branch, for the
// spec view. Only specs that relay state lists are read, by their listed
// name, with git show (an argument list, no shell), at most 1 MB.

import { execFile } from 'node:child_process';
import type { Hono } from 'hono';
import type { BoardEnv } from './app.ts';
import type { StateService } from './state.ts';

export interface SpecDeps {
  state: StateService;
  repo: string;
}

const MAX_BYTES = 1024 * 1024;
const SPEC_NAME = /^\d{3}-[\w.-]+$/;

interface StateWithSpecs {
  mainBranch?: string;
  specs?: { number?: string; name?: string }[];
}

/** git show <ref>:<path>; null when it fails or is too large. */
export function gitShow(repo: string, ref: string, path: string, maxBytes = MAX_BYTES): Promise<string | null> {
  return new Promise((resolve) => {
    execFile('git', ['-C', repo, 'show', '--no-textconv', `${ref}:${path}`], { maxBuffer: maxBytes, encoding: 'utf8' }, (error, stdout) => {
      resolve(error ? null : stdout);
    });
  });
}

export function registerSpec(app: Hono<BoardEnv>, deps: SpecDeps): void {
  app.get('/api/spec/:number', async (c) => {
    const number = c.req.param('number');
    if (!/^\d{3}$/.test(number)) return c.json({ error: 'A spec number has three digits.' }, 400);
    const state = deps.state.current().state as StateWithSpecs | null;
    const name = state?.specs?.find((s) => s.number === number)?.name;
    if (!name || !SPEC_NAME.test(name)) return c.json({ error: `Spec ${number} is not in the state.` }, 404);
    // A branch name that could read as a git option is not used.
  const main = /^\w[\w./-]*$/.test(state?.mainBranch ?? '') ? state!.mainBranch! : 'main';
    const path = `docs/specs/${name}.md`;
    // The main branch on the remote, else the local one.
    for (const ref of [`origin/${main}`, main]) {
      const text = await gitShow(deps.repo, ref, path);
      if (text !== null) return c.json({ number, name, ref, text });
    }
    return c.json({ error: `Spec ${number} is not on ${main} yet (it may exist only on the integration branch).` }, 404);
  });
}
