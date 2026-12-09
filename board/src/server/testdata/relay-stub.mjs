// Stand-in for relay in the board's tests (RELAY_CMD = node relay-stub.mjs).
// "state -Json" prints the file named by RELAY_STUB_STATE; a file containing
// FAIL makes it exit 1. "stop", "approve", "answer" and "spec-approve" change that state. Every call appends its arguments as one JSON line to
// RELAY_STUB_CALLS, and the most calls ever running at once go to
// RELAY_STUB_MAX (to prove that the board never runs two at a time).
import { appendFileSync, existsSync, mkdirSync, readFileSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const args = process.argv.slice(2);
const running = process.env.RELAY_STUB_RUNNING;
const marker = running ? join(running, String(process.pid)) : null;
if (marker) {
  mkdirSync(running, { recursive: true });
  writeFileSync(marker, '');
  const now = readdirSync(running).length;
  const maxFile = process.env.RELAY_STUB_MAX;
  const max = maxFile && existsSync(maxFile) ? Number(readFileSync(maxFile, 'utf8')) : 0;
  if (maxFile && now > max) writeFileSync(maxFile, String(now));
}
if (process.env.RELAY_STUB_CALLS) appendFileSync(process.env.RELAY_STUB_CALLS, JSON.stringify(args) + '\n');

const delay = Number(process.env.RELAY_STUB_DELAY_MS ?? '0');
if (delay > 0) await new Promise((resolve) => setTimeout(resolve, delay));
if (marker) rmSync(marker, { force: true });

if (args[0] === 'state') {
  const text = readFileSync(process.env.RELAY_STUB_STATE, 'utf8');
  if (text.includes('FAIL')) {
    process.stderr.write('stub: relay state failed\n');
    process.exit(1);
  }
  process.stdout.write(text);
  process.exit(0);
}
// Commands that change the state the stub reports, like relay would.
const by = (args.find((a) => a.startsWith('-By:')) ?? '-By:someone').slice(4);
function changeState(change) {
  const file = process.env.RELAY_STUB_STATE;
  if (!file || !existsSync(file)) return;
  const state = JSON.parse(readFileSync(file, 'utf8'));
  change(state);
  writeFileSync(file, JSON.stringify(state));
}
function stamp() {
  const d = new Date();
  const p = (n) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}`;
}
if (args[0] === 'approve' && !process.env.RELAY_STUB_EXIT) {
  changeState((state) => {
    for (const gate of state.gates ?? []) if (gate.key === args[1]) Object.assign(gate, { approved: true, approvedBy: by });
  });
}
if (args[0] === 'answer' && !process.env.RELAY_STUB_EXIT) {
  const text = (args.find((a) => a.startsWith('-Second:')) ?? '-Second:').slice(8);
  changeState((state) => {
    const question = (state.questions ?? []).filter((q) => q.key === args[1]).pop();
    if (question) question.answers.push(`answer from ${by} (${stamp()}): ${text}`);
  });
}
if (args[0] === 'spec-approve' && !process.env.RELAY_STUB_EXIT) {
  const decision = (args.find((a) => a.startsWith('-Decision:')) ?? '-Decision:').slice(10);
  changeState((state) => {
    for (const spec of state.specs ?? []) {
      if (spec.number !== args[1]) continue;
      spec.status = `approved (${stamp().slice(0, 10)}, ${by}: ${decision})`;
      spec.group = 'approved';
    }
  });
}
if (args[0] === 'stop' && !process.env.RELAY_STUB_EXIT) {
  changeState((state) => {
    state.stop = args.includes('-Clear') ? null : { by, time: new Date().toISOString(), via: 'command line' };
  });
}

// Other commands: exit code from RELAY_STUB_EXIT, a few lines of output.
process.stdout.write(`stub ran: ${args.join(' ')}\nline 2\n`);
process.exit(Number(process.env.RELAY_STUB_EXIT ?? '0'));
