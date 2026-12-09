// Specs: every spec with its progress, filtered by group and searched by
// title. A click opens the spec (#/specs/<NNN>).

import { useState } from 'react';
import type { RelayState, Spec } from './types.ts';
import { Card } from './ui.tsx';

const GROUPS: { id: Spec['group'] | 'all'; label: string }[] = [
  { id: 'all', label: 'All' },
  { id: 'progress', label: 'In progress' },
  { id: 'approved', label: 'Approved' },
  { id: 'draft', label: 'Draft' },
  { id: 'done', label: 'Done' },
];

export function Specs({ state }: { state: RelayState }) {
  const [group, setGroup] = useState<Spec['group'] | 'all'>('all');
  const [search, setSearch] = useState('');
  const needle = search.trim().toLowerCase();
  const shown = state.specs.filter((s) => (group === 'all' || s.group === group) && (!needle || s.title.toLowerCase().includes(needle)));

  return (
    <div className="view specs">
      <Card>
        <div className="filters">
          <div className="segmented" role="group" aria-label="Group">
            {GROUPS.map((g) => (
              <button key={g.id} type="button" className={g.id === group ? 'active' : ''} aria-pressed={g.id === group} onClick={() => setGroup(g.id)}>
                {g.label} ({g.id === 'all' ? state.specs.length : state.specs.filter((s) => s.group === g.id).length})
              </button>
            ))}
          </div>
          <label className="search">
            Search
            <input type="search" value={search} onChange={(e) => setSearch(e.target.value)} placeholder="Title" />
          </label>
        </div>
      </Card>
      <ul className="rows spec-list" data-testid="spec-list">
        {shown.map((s) => (
          <li key={s.number} className="card spec-row">
            <a href={`#/specs/${s.number}`} className="spec-title">
              {s.title}
            </a>
            <span className="count">
              {s.done}/{s.total}
            </span>
            <div className="bar" aria-hidden="true">
              <i className={`w${Math.round((s.total ? s.done / s.total : 0) * 20) * 5}`} />
            </div>
            <span className="sub">
              {s.group} · {s.status}
              {s.next && s.group !== 'done' ? ` · next: ${s.next}` : ''}
            </span>
          </li>
        ))}
        {shown.length === 0 && <li className="sub">No spec matches.</li>}
      </ul>
    </div>
  );
}
