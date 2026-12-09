// Talking to the board server: who is logged in, the live state over
// Server-Sent Events (reconnects by itself), and the action buttons.

import { useEffect, useState } from 'react';
import type { Me, Snapshot } from './types.ts';

export async function fetchMe(): Promise<Me | null> {
  const res = await fetch('/api/me', { credentials: 'same-origin' });
  if (res.status === 401) return null;
  if (!res.ok) throw new Error(`/api/me: ${res.status}`);
  return (await res.json()) as Me;
}

export interface Live {
  snapshot: Snapshot | null;
  connected: boolean;
}

/** The newest snapshot from /api/events and whether the stream is up. */
export function useLiveState(): Live {
  const [snapshot, setSnapshot] = useState<Snapshot | null>(null);
  const [connected, setConnected] = useState(false);
  useEffect(() => {
    // EventSource reconnects by itself after a network error, but gives up
    // for good after an error answer (a proxy's 502 while the board restarts,
    // a login proxy's redirect). Then a new one is opened after a pause that
    // grows from 2 s to 30 s.
    let source: EventSource | null = null;
    let retry: ReturnType<typeof setTimeout> | null = null;
    let delay = 2000;
    let stopped = false;

    const connect = () => {
      source = new EventSource('/api/events');
      source.addEventListener('open', () => {
        setConnected(true);
        delay = 2000;
      });
      source.addEventListener('state', (event) => {
        setConnected(true);
        setSnapshot(JSON.parse((event as MessageEvent<string>).data) as Snapshot);
      });
      source.addEventListener('error', () => {
        setConnected(false);
        // Logged out (session expired): back to the login.
        void fetchMe().then(
          (me) => {
            if (!me) window.location.assign('/login');
          },
          () => undefined,
        );
        if (source && source.readyState === EventSource.CLOSED && !stopped && !retry) {
          source.close();
          retry = setTimeout(() => {
            retry = null;
            if (!stopped) connect();
          }, delay);
          delay = Math.min(delay * 2, 30_000);
        }
      });
    };
    connect();
    return () => {
      stopped = true;
      if (retry) clearTimeout(retry);
      source?.close();
    };
  }, []);
  return { snapshot, connected };
}

export interface ActionResult {
  ok: boolean;
  code?: number;
  output?: string;
  error?: string;
}

/** Runs a board action (a relay command); never throws. */
export async function postAction(name: string, body?: Record<string, unknown>): Promise<ActionResult> {
  try {
    const res = await fetch(`/api/actions/${name}`, {
      method: 'POST',
      credentials: 'same-origin',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(body ?? {}),
    });
    const json = (await res.json().catch(() => ({}))) as ActionResult;
    return { ...json, ok: res.ok && json.ok !== false };
  } catch (error) {
    return { ok: false, error: (error as Error).message };
  }
}

/** "2026-12-09T07:40:00+01:00" -> "07:40" today, else "2026-12-09 07:40". */
export function shortTime(iso: string | null | undefined): string {
  if (!iso) return '';
  const date = new Date(iso);
  if (Number.isNaN(date.getTime())) return iso;
  const pad = (n: number) => String(n).padStart(2, '0');
  const hm = `${pad(date.getHours())}:${pad(date.getMinutes())}`;
  const today = new Date();
  if (date.toDateString() === today.toDateString()) return hm;
  return `${date.getFullYear()}-${pad(date.getMonth() + 1)}-${pad(date.getDate())} ${hm}`;
}
