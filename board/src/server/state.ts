// The live state: runs `relay state -Json` every RELAY_BOARD_REFRESH seconds,
// at once after an action (refresh()), and when files under .relay/ or
// .git/refs/ change (debounced 1 s). Keeps the last good state when a call
// fails and adds an error note. Listeners hear about every change.

import { watch } from 'node:fs';
import type { FSWatcher } from 'node:fs';
import { existsSync } from 'node:fs';
import { join } from 'node:path';
import type { RelayRunner } from './relay.ts';

export interface Snapshot {
  /** The last good output of relay state -Json (board/STATE.md), null before the first one. */
  state: unknown;
  /** Why the last call failed, null when it worked. */
  error: string | null;
  /** When the last good state was read (ISO), null before the first one. */
  updated: string | null;
}

export interface StateServiceOptions {
  runner: RelayRunner;
  repo: string;
  refreshSeconds: number;
  /** Watch .relay/ and .git/refs/ (off in some tests). */
  watchFiles?: boolean;
  debounceMs?: number;
}

type Listener = (snapshot: Snapshot) => void;

// Files in .relay/ that make up relay state. Logs, feedback and the static
// dashboard change all the time during a run and are left out.
const RELAY_STATE_FILE = /^(STOP|queue\.json|queue-next-id|gates\.json|approvals\.json|answers\.json|asked\.json|autopilot-[^\\/]*\.lock)$/;

/** True when a change of this file (relative to .relay/) can change relay state. */
export function isStateFile(relative: string): boolean {
  return RELAY_STATE_FILE.test(relative);
}

/** Hides passwords and tokens in URLs (https://user:token@host) in error notes. */
export function maskCredentials(text: string): string {
  return text.replace(/(\b[a-z][a-z0-9+.-]*:\/\/)[^/\s:@]+(:[^/\s@]*)?@/gi, '$1***@');
}

/** The state without fields that change on every read (relay state's "generated"). */
function comparableState(state: unknown): unknown {
  if (state && typeof state === 'object' && !Array.isArray(state)) {
    const { generated: _generated, ...rest } = state as Record<string, unknown>;
    return rest;
  }
  return state;
}

/** stdout of relay state -Json as an object; throws when it is not one. */
export function parseState(stdout: string): unknown {
  const text = stdout.trim();
  try {
    return JSON.parse(text);
  } catch {
    // Something printed before the JSON (should not happen): take the last JSON line.
    const line = text.split(/\r?\n/).reverse().find((l) => l.trim().startsWith('{'));
    if (!line) throw new Error('relay state printed no JSON');
    return JSON.parse(line);
  }
}

export class StateService {
  private snapshot: Snapshot = { state: null, error: null, updated: null };
  private serialized = JSON.stringify(this.snapshot);
  private readonly listeners = new Set<Listener>();
  private inFlight: Promise<void> | null = null;
  private again = false;
  private timer: NodeJS.Timeout | null = null;
  private debounce: NodeJS.Timeout | null = null;
  private watchers: FSWatcher[] = [];
  private readonly options: Required<StateServiceOptions>;

  constructor(options: StateServiceOptions) {
    this.options = { watchFiles: true, debounceMs: 1000, ...options };
  }

  current(): Snapshot {
    return this.snapshot;
  }

  subscribe(listener: Listener): () => void {
    this.listeners.add(listener);
    return () => this.listeners.delete(listener);
  }

  /**
   * Reads the state now. A call while one is running does not start a
   * second relay process; it makes the running one read once more when done,
   * so the caller still gets a state read after its request.
   */
  refresh(): Promise<void> {
    if (this.inFlight) {
      this.again = true;
      return this.inFlight;
    }
    this.inFlight = (async () => {
      try {
        do {
          this.again = false;
          await this.readOnce();
        } while (this.again);
      } finally {
        // Cleared here, not in a later callback, so a refresh() right after
        // the last read starts a new one.
        this.inFlight = null;
      }
    })();
    return this.inFlight;
  }

  private async readOnce(): Promise<void> {
    const result = await this.options.runner.call(['state', '-Json']);
    let next: Snapshot;
    if (result.code === 0) {
      try {
        next = { state: parseState(result.stdout), error: null, updated: new Date().toISOString() };
      } catch (error) {
        next = { ...this.snapshot, error: `relay state: ${(error as Error).message}` };
      }
    } else {
      const tail = (result.stderr || result.stdout).trim().split(/\r?\n/).slice(-5).join('\n');
      const what = result.timedOut ? 'timed out' : `failed (exit code ${result.code})`;
      next = { ...this.snapshot, error: maskCredentials(`relay state ${what}: ${tail}`) };
    }
    if (next.state && typeof next.state === 'object') {
      const notes = (next.state as { notes?: unknown }).notes;
      if (Array.isArray(notes)) (next.state as { notes: unknown[] }).notes = notes.map((n) => maskCredentials(String(n)));
    }
    // "updated" and relay's "generated" change on every read; only a
    // different state or error counts as a change.
    const comparable = JSON.stringify({ state: comparableState(next.state), error: next.error });
    const changed = comparable !== this.serialized;
    this.snapshot = next;
    if (changed) {
      this.serialized = comparable;
      for (const listener of this.listeners) listener(next);
    }
  }

  /** Reads now, then every refreshSeconds, and watches the files. */
  start(): void {
    void this.refresh();
    this.timer = setInterval(() => void this.refresh(), this.options.refreshSeconds * 1000);
    if (this.options.watchFiles) this.watchFolders();
  }

  stop(): void {
    if (this.timer) clearInterval(this.timer);
    if (this.debounce) clearTimeout(this.debounce);
    for (const w of this.watchers) w.close();
    this.watchers = [];
  }

  private watchFolders(): void {
    const relayFolder = join(this.options.repo, '.relay');
    for (const folder of [relayFolder, join(this.options.repo, '.git', 'refs')]) {
      if (!existsSync(folder)) continue;
      try {
        const watcher = watch(folder, { recursive: true }, (_event, name) => {
          // In .relay/ only the files that make up relay state count.
          if (folder === relayFolder && (!name || !isStateFile(String(name)))) return;
          if (this.debounce) clearTimeout(this.debounce);
          this.debounce = setTimeout(() => void this.refresh(), this.options.debounceMs);
        });
        watcher.on('error', () => undefined);
        this.watchers.push(watcher);
      } catch {
        // No file watching here (e.g. a file system without it): polling still works.
      }
    }
  }
}
