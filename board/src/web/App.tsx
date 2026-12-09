// The board page: header with the live dot and the person, navigation
// (tabs at the top on a desktop, at the bottom on a phone) and the views.

import { useEffect, useState } from 'react';
import { fetchMe, shortTime, useLiveState } from './api.ts';
import { Overview } from './Overview.tsx';
import { Inbox } from './Inbox.tsx';
import { Specs } from './Specs.tsx';
import { SpecDetail } from './SpecDetail.tsx';
import { Results } from './Results.tsx';
import { waitingCount } from './derive.ts';
import type { Me } from './types.ts';

const TABS = [
  { id: 'overview', label: 'Overview' },
  { id: 'inbox', label: 'Inbox' },
  { id: 'specs', label: 'Specs' },
  { id: 'results', label: 'Results' },
] as const;
type TabId = (typeof TABS)[number]['id'];

/** The part after the tab: "#/specs/051" -> "051". */
function routeParam(): string {
  return window.location.hash.replace(/^#\/?/, '').split('/')[1] ?? '';
}

function tabFromHash(): TabId {
  const id = window.location.hash.replace(/^#\/?/, '').split('/')[0];
  return (TABS.find((t) => t.id === id)?.id ?? 'overview') as TabId;
}

export function App() {
  const [me, setMe] = useState<Me | null>(null);
  const [meError, setMeError] = useState<string | null>(null);
  const [tab, setTab] = useState<TabId>(tabFromHash());
  const [param, setParam] = useState(routeParam());
  const { snapshot, connected } = useLiveState();

  useEffect(() => {
    fetchMe().then(
      (who) => {
        if (who) setMe(who);
        else window.location.assign('/login');
      },
      (error: Error) => setMeError(`Could not reach the board server: ${error.message}. Reload the page to try again.`),
    );
    const onHash = () => {
      setTab(tabFromHash());
      setParam(routeParam());
    };
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);

  const state = snapshot?.state ?? null;
  return (
    <div className="app">
      <header className="top">
        <div className="title">
          <span className={`dot ${connected ? 'live' : 'down'}`} data-testid="live-dot" title={connected ? 'Live' : 'Reconnecting'} />
          <span className="visually-hidden" role="status">
            {connected ? 'Live' : 'Reconnecting'}
          </span>
          <h1>{state?.repo ?? 'relay board'}</h1>
          {state && <span className="sub">branch {state.branch}</span>}
        </div>
        {me && (
          <form method="post" action="/logout" className="me">
            <span data-testid="me">
              {me.name} ({me.role})
            </span>
            <button type="submit" className="link">
              Log out
            </button>
          </form>
        )}
      </header>
      <nav className="tabs" aria-label="Views">
        {TABS.map((t) => (
          <a key={t.id} href={`#/${t.id}`} className={t.id === tab ? 'active' : ''} aria-current={t.id === tab ? 'page' : undefined}>
            {t.label}
            {t.id === 'inbox' && state && waitingCount(state) > 0 && (
              <span className="count-badge" data-testid="inbox-badge" aria-label={`${waitingCount(state)} waiting`}>
                {waitingCount(state)}
              </span>
            )}
          </a>
        ))}
      </nav>
      <main>
        {snapshot?.error && (
          <p className="note" role="status">
            {snapshot.error}
            {snapshot.updated ? ` (showing the state of ${shortTime(snapshot.updated)})` : ''}
          </p>
        )}
        {state?.notes.map((note, i) => (
          <p key={i} className="note">
            {note}
          </p>
        ))}
        {meError && (
          <p className="note" role="alert">
            {meError}
          </p>
        )}
        {!state || !me ? (
          <p className="sub">{snapshot?.error && !state ? 'No state yet: relay state did not answer (see above).' : 'Loading the state...'}</p>
        ) : tab === 'overview' ? (
          <Overview state={state} me={me} />
        ) : tab === 'inbox' ? (
          <Inbox state={state} me={me} />
        ) : tab === 'specs' ? (
          /^\d{3}$/.test(param) ? <SpecDetail state={state} me={me} number={param} /> : <Specs state={state} />
        ) : (
          <Results state={state} me={me} param={param} />
        )}
      </main>
    </div>
  );
}
