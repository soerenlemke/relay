// Runs relay commands for the board. Arguments go to the process as a list,
// never through a shell. Short calls (state, actions) run one at a time; a
// long run (queue run) is started in the background on its own.

import { spawn } from 'node:child_process';

export interface RelayResult {
  code: number;
  stdout: string;
  stderr: string;
  /** True when the call was killed after the time limit. */
  timedOut?: boolean;
}

export interface RelayRunnerOptions {
  /** Program and its first arguments, e.g. ['pwsh', '-NoProfile', '-File', 'scripts/relay.ps1']. */
  command: string[];
  /** Working folder: the repository. */
  cwd: string;
  /** Kill a short call after this long (default 5 minutes). */
  timeoutMs?: number;
}

const MAX_OUTPUT = 32 * 1024 * 1024;

function run(command: string[], args: string[], cwd: string, timeoutMs: number): Promise<RelayResult> {
  return new Promise((resolve) => {
    const [program, ...first] = command;
    if (!program) {
      resolve({ code: 127, stdout: '', stderr: 'RELAY_CMD is empty.' });
      return;
    }
    let child: ReturnType<typeof spawn>;
    try {
      child = spawn(program, [...first, ...args], { cwd, shell: false, windowsHide: true });
    } catch (error) {
      // spawn throws at once for some inputs (a NUL byte, a .cmd file on Windows).
      resolve({ code: 127, stdout: '', stderr: (error as Error).message });
      return;
    }
    let stdout = '';
    let stderr = '';
    let timedOut = false;
    const timer = setTimeout(() => {
      timedOut = true;
      child.kill();
    }, timeoutMs);
    child.stdout?.on('data', (chunk: Buffer) => {
      if (stdout.length < MAX_OUTPUT) stdout += chunk.toString('utf8');
    });
    child.stderr?.on('data', (chunk: Buffer) => {
      if (stderr.length < MAX_OUTPUT) stderr += chunk.toString('utf8');
    });
    child.on('error', (error) => {
      clearTimeout(timer);
      resolve({ code: 127, stdout, stderr: `${stderr}${error.message}` });
    });
    child.on('close', (code, signal) => {
      clearTimeout(timer);
      resolve({ code: code ?? (signal ? 128 : 1), stdout, stderr, timedOut });
    });
  });
}

export class RelayRunner {
  private readonly options: Required<RelayRunnerOptions>;
  private chain: Promise<unknown> = Promise.resolve();
  private background: Promise<RelayResult> | null = null;

  constructor(options: RelayRunnerOptions) {
    this.options = { timeoutMs: 5 * 60_000, ...options };
  }

  /** Runs one relay command after the ones before it have finished. */
  call(args: string[]): Promise<RelayResult> {
    const next = this.chain.then(() => run(this.options.command, args, this.options.cwd, this.options.timeoutMs));
    // A failed call must not stop the chain.
    this.chain = next.catch(() => undefined);
    return next;
  }

  /** True while a background run started by start() is still going. */
  get busy(): boolean {
    return this.background !== null;
  }

  /**
   * Starts a long command (queue run) without waiting and without blocking
   * short calls. Returns false when one is still running.
   */
  start(args: string[], onDone?: (result: RelayResult) => void): boolean {
    if (this.background) return false;
    this.background = run(this.options.command, args, this.options.cwd, 24 * 3600_000);
    void this.background.then((result) => {
      this.background = null;
      onDone?.(result);
    });
    return true;
  }
}
