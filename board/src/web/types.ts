// Shapes of the state the board shows: the output of `relay state -Json`
// (fields documented in board/STATE.md) inside the server's snapshot.

export interface Lock {
  branch: string;
  pid: number;
  host: string;
  started: string | null;
}

export interface StopSwitch {
  by: string;
  time: string | null;
  via: string;
}

export interface Job {
  id: string;
  specs: string[];
  branch: string;
  state: 'waiting' | 'running' | 'done' | 'stopped' | 'gate';
  added: string | null;
  started: string | null;
  ended: string | null;
  reason: string;
  issue: string;
}

export interface AcceptanceItem {
  text: string;
  done: boolean;
  manual: boolean;
}

export interface Task {
  number: number;
  title: string;
  done: boolean;
  model: string;
  acceptance: AcceptanceItem[];
}

export interface SpecQuestion {
  line: number;
  text: string;
  decided: boolean;
  recommendation: string;
}

export interface Spec {
  number: string;
  name: string;
  title: string;
  status: string;
  group: 'progress' | 'approved' | 'draft' | 'done';
  done: number;
  total: number;
  next: string;
  tasks: Task[];
  questions: SpecQuestion[];
}

export interface Gate {
  key: string;
  spec: string;
  task: number;
  branch: string;
  time: string | null;
  gates: { name: string; files: string[] }[];
  approved: boolean;
  approvedBy: string | null;
}

export interface Question {
  spec: string;
  task: number;
  key: string;
  text: string;
  answers: string[];
  line: string;
  lines: string[];
}

export interface Run {
  run: string;
  branch?: string;
  spec: string;
  task: number;
  start: string | null;
  end: string | null;
  minutes: number;
  builds: number;
  rounds: number;
  models?: { build: string; review: string };
  gates: string[];
  result: string;
  reason?: string;
  costUsd: number | null;
  inputTokens: number | null;
  outputTokens: number | null;
}

export interface Commit {
  sha: string;
  short: string;
  date: string;
  subject: string;
  spec: string | null;
  task: number | null;
}

export interface CiRun {
  created: string;
  status: string;
  conclusion: string;
  sha: string;
  title: string;
}

export interface RelayState {
  generated: string;
  repo: string;
  branch: string;
  mainBranch: string;
  logBranch?: string;
  notes: string[];
  locks: Lock[];
  stop: StopSwitch | null;
  queue: Job[];
  specs: Spec[];
  gates: Gate[];
  questions: Question[];
  log: string[];
  runs: Run[];
  commits: Commit[];
  ci: CiRun[] | null;
  pr: { url: string } | null;
}

export interface Snapshot {
  state: RelayState | null;
  error: string | null;
  updated: string | null;
}

export interface Me {
  name: string;
  role: 'maintainer' | 'viewer';
  auth: 'password' | 'proxy';
}
