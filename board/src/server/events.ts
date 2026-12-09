// GET /api/state (the current snapshot) and GET /api/events: a Server-Sent
// Events stream that sends the full snapshot on connect and whenever it
// changes ("state" events), with a heartbeat every 25 s ("ping").

import type { Hono } from 'hono';
import { streamSSE } from 'hono/streaming';
import type { BoardEnv } from './app.ts';
import type { Snapshot, StateService } from './state.ts';

export const HEARTBEAT_MS = 25_000;

export function registerEvents(app: Hono<BoardEnv>, state: StateService, heartbeatMs: number = HEARTBEAT_MS): void {
  app.get('/api/state', (c) => c.json(state.current()));

  app.get('/api/events', (c) => {
    c.header('Cache-Control', 'no-store');
    return streamSSE(c, async (stream) => {
      let open = true;
      const send = (snapshot: Snapshot) => stream.writeSSE({ event: 'state', data: JSON.stringify(snapshot) });
      // Writes run one after the other. A slow client gets only the newest
      // state: a change that arrives while one is waiting replaces it.
      let writing: Promise<void> = send(state.current());
      let pending: Snapshot | null = null;
      const unsubscribe = state.subscribe((snapshot) => {
        const queued = pending !== null;
        pending = snapshot;
        if (queued) return;
        writing = writing
          .then(() => {
            const next = pending;
            pending = null;
            return open && next ? send(next) : undefined;
          })
          .catch(() => undefined);
      });
      const heartbeat = setInterval(() => {
        writing = writing.then(() => (open ? stream.writeSSE({ event: 'ping', data: '' }) : undefined)).catch(() => undefined);
      }, heartbeatMs);
      await new Promise<void>((resolve) => {
        stream.onAbort(() => {
          open = false;
          resolve();
        });
      });
      clearInterval(heartbeat);
      unsubscribe();
    });
  });
}
