// The stub state the end-to-end tests start from: a run on mvp in spec 051,
// a queue, a gate, an open question, log lines, runs, commits and CI.
export function baseState() {
  const now = new Date();
  const started = new Date(now.getTime() - 30 * 60_000).toISOString();
  return {
    generated: now.toISOString(),
    repo: 'demo-shop',
    branch: 'mvp',
    mainBranch: 'main',
    logBranch: 'mvp',
    logDir: 'docs/autopilot',
    notes: [] as string[],
    locks: [{ branch: 'mvp', pid: 4242, host: 'server', started }] as { branch: string; pid: number; host: string; started: string }[],
    stop: null as null | { by: string; time: string; via: string },
    queue: [
      { id: '1', specs: ['051'], branch: 'mvp', state: 'running', added: started, started, ended: null, reason: '', issue: '' },
      { id: '2', specs: ['052', '053'], branch: 'mvp', state: 'waiting', added: started, started: null, ended: null, reason: '', issue: '' },
    ] as { id: string; specs: string[]; branch: string; state: string; added: string; started: string | null; ended: string | null; reason: string; issue: string }[],
    specs: [
      spec('050', 'Checkout', 'approved (2026-12-01)', 'done', 3, 3),
      spec('051', 'Search', 'approved (2026-12-08)', 'progress', 3, 12),
      spec('052', 'Wishlist', 'approved (2026-12-08)', 'approved', 0, 4),
      spec('053', 'Reviews <b>bold</b>', 'draft', 'draft', 0, 2),
    ],
    gates: [
      {
        key: '051-t2',
        spec: '051',
        task: 2,
        branch: 'mvp',
        time: started,
        gates: [{ name: 'dependencies', files: ['package.json', 'package-lock.json'] }],
        approved: false,
        approvedBy: null as string | null,
      },
    ],
    questions: [
      { spec: '051', task: 1, key: '051-t1', text: 'open acceptance item: (manual) search on a phone', answers: [] as string[], line: '', lines: [] as string[] },
      { spec: '052', task: 1, key: '052-t1', text: 'open question: **Which store?** Recommendation: local storage.', answers: [] as string[], line: '', lines: [] as string[] },
    ],
    log: ['- 2026-12-09 06:10 - 050-t3 - checks ok - 1 build(s), 0 feedback round(s)', '- 2026-12-09 07:20 - 051-t1 - checks ok - 2 build(s), 1 feedback round(s)'],
    runs: [
      { run: 'r1', branch: 'mvp', spec: '050', task: 2, start: started, end: started, minutes: 12.5, builds: 2, rounds: 1, gates: [], result: 'shipped', costUsd: 0.42, inputTokens: 1000, outputTokens: 200 },
    ] as unknown[],
    commits: [] as unknown[],
    ci: [{ created: started, status: 'completed', conclusion: 'success', sha: 'abc1234', title: 'feat: Search index (spec 051, task 1)' }],
    pr: { url: 'https://github.com/acme/demo-shop/pull/7' } as { url: string } | null,
  };
}

/** "053", "Reviews <b>bold</b>" -> "053-reviews-b-bold-b" (the spec's file name without .md). */
export function specName(number: string, name: string): string {
  return `${number}-${name.toLowerCase().replace(/[^a-z]+/g, '-').replace(/^-|-$/g, '')}`;
}

/** The spec files of the fixture repository (main branch), with some HTML to be shown as text. */
export function specFiles(): Record<string, string> {
  const files: Record<string, string> = {};
  for (const s of baseState().specs) {
    files[`${s.name}.md`] =
      `# ${s.title}\n\n**Status:** ${s.status}\n\n## Goal\n\nThe goal of ${s.title}. <script>window.specScriptRan = true</script>\n\n` +
      `## Tasks\n\n${s.tasks.map((t) => `### [${t.done ? 'x' : ' '}] Task ${t.number} - ${t.title}`).join('\n\n')}\n`;
  }
  return files;
}

function spec(number: string, name: string, status: string, group: string, done: number, total: number) {
  const tasks = Array.from({ length: total }, (_, i) => ({
    number: i + 1,
    title: `${name} step ${i + 1}`,
    done: i < done,
    model: '',
    acceptance: [
      { text: 'works', done: i < done, manual: false },
      { text: `try ${name.toLowerCase()} step ${i + 1} by hand`, done: false, manual: true },
    ],
  }));
  return {
    number,
    name: specName(number, name),
    title: `${number} - ${name}`,
    status,
    group,
    done,
    total,
    next: done < total ? `Task ${done + 1}: ${name} step ${done + 1}` : '',
    tasks,
    questions: [{ line: 40, text: '**Which store?** Recommendation: local storage.', decided: false, recommendation: 'local storage.' }],
  };
}
