// One commit's diff from GET /api/diff/<sha>: the commit and its file
// summary, then one collapsible block per file with added and removed lines
// coloured. A small renderer of its own (no library).

import { useEffect, useState } from 'react';

interface FileDiff {
  path: string;
  lines: string[];
  added: number;
  removed: number;
}

/** Splits `git show --stat --patch` output into the head and one part per file. */
export function parseDiff(text: string): { head: string; files: FileDiff[] } {
  const lines = text.split('\n');
  const files: FileDiff[] = [];
  const head: string[] = [];
  let current: FileDiff | null = null;
  for (const line of lines) {
    const start = /^diff --git a\/(.+) b\/(.+)$/.exec(line);
    if (start) {
      current = { path: start[2]!, lines: [], added: 0, removed: 0 };
      files.push(current);
      continue;
    }
    if (!current) {
      head.push(line);
      continue;
    }
    current.lines.push(line);
    if (line.startsWith('+') && !line.startsWith('+++')) current.added++;
    else if (line.startsWith('-') && !line.startsWith('---')) current.removed++;
  }
  return { head: head.join('\n').trimEnd(), files };
}

function lineClass(line: string): string {
  if (line.startsWith('+++') || line.startsWith('---') || /^(index|new file|deleted file|similarity|rename|old mode|new mode|Binary)/.test(line)) return 'meta';
  if (line.startsWith('@@')) return 'hunk';
  if (line.startsWith('+')) return 'add';
  if (line.startsWith('-')) return 'del';
  return '';
}

const MAX_LINES_SHOWN = 3000;

/** One file; its lines are only rendered while it is open (a big diff stays usable on a phone). */
function FileBlock({ file, startOpen }: { file: FileDiff; startOpen: boolean }) {
  const [open, setOpen] = useState(startOpen);
  const [all, setAll] = useState(false);
  const lines = all ? file.lines : file.lines.slice(0, MAX_LINES_SHOWN);
  return (
    <details className="diff-file" open={open} onToggle={(e) => setOpen((e.currentTarget as HTMLDetailsElement).open)}>
      <summary>
        <code>{file.path}</code> <span className="ok">+{file.added}</span> <span className="bad">-{file.removed}</span>
      </summary>
      {open && (
        <pre className="diff-lines">
          {lines.map((line, n) => (
            <span key={n} className={`dl ${lineClass(line)}`}>
              {line}
              {'\n'}
            </span>
          ))}
        </pre>
      )}
      {open && !all && file.lines.length > MAX_LINES_SHOWN && (
        <button type="button" onClick={() => setAll(true)}>
          Show all {file.lines.length} lines
        </button>
      )}
    </details>
  );
}

export function Diff({ sha }: { sha: string }) {
  const [data, setData] = useState<{ text: string; truncated: boolean } | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    let current = true;
    fetch(`/api/diff/${encodeURIComponent(sha)}`, { credentials: 'same-origin' })
      .then(async (res) => {
        const json = (await res.json()) as { text?: string; truncated?: boolean; error?: string };
        if (!current) return;
        if (res.ok && typeof json.text === 'string') setData({ text: json.text, truncated: !!json.truncated });
        else setError(json.error ?? `Error ${res.status}`);
      })
      .catch((e: Error) => current && setError(e.message));
    return () => {
      current = false;
    };
  }, [sha]);

  if (error) return <p className="note">{error}</p>;
  if (!data) return <p className="sub">Loading the diff...</p>;
  const { head, files } = parseDiff(data.text);
  return (
    <div className="diff" data-testid="diff">
      <pre className="diff-head">{head}</pre>
      {data.truncated && <p className="note">The diff is longer than 1 MB; the rest is cut off.</p>}
      {files.map((file, i) => (
        <FileBlock key={`${file.path}-${i}`} file={file} startOpen={i < 5} />
      ))}
    </div>
  );
}
