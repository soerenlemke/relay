// The board's HTTP app (Hono): security headers, login, roles and the
// Origin check in front of everything else. /health is the only path that
// answers without a login.

import { readFile } from 'node:fs/promises';
import { join } from 'node:path';
import { serveStatic } from '@hono/node-server/serve-static';
import { Hono } from 'hono';
import type { Context, MiddlewareHandler } from 'hono';
import { bodyLimit } from 'hono/body-limit';
import { deleteCookie, getCookie, setCookie } from 'hono/cookie';
import type { BoardConfig } from './config.ts';
import {
  LoginLimiter,
  SESSION_COOKIE,
  SESSION_HOURS,
  checkPassword,
  createSessionToken,
  isTrustedProxy,
  readSessionToken,
  roleOf,
} from './auth.ts';
import type { Person } from './auth.ts';
import { registerEvents } from './events.ts';
import { registerActions } from './actions.ts';
import type { ActionDeps } from './actions.ts';
import type { StateService } from './state.ts';
import { registerSpec } from './spec.ts';
import { registerDiff } from './diff.ts';
import { registerChecks } from './checks.ts';

export interface AppDeps {
  config: BoardConfig;
  /** Address of the connected client (the proxy, behind one). Tests pass their own. */
  remoteAddress?: (c: Context) => string | undefined;
  /** The live state (GET /api/state, GET /api/events). */
  state?: StateService;
  /** The buttons: POST /api/actions/<name>. */
  actions?: ActionDeps;
  /** Folder of the built page (dist/web); without it the server has no page. */
  staticRoot?: string;
  /** Adds the routes of later parts (state, actions, page) after login and checks. */
  extend?: (app: Hono<BoardEnv>) => void;
}

export type BoardEnv = { Variables: { person: Person } };

// Inline scripts and styles are not allowed; the page loads its own files only.
const CSP =
  "default-src 'self'; script-src 'self'; style-src 'self'; img-src 'self' data:; connect-src 'self'; " +
  "font-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'; object-src 'none'";

function defaultRemoteAddress(c: Context): string | undefined {
  const env = c.env as { incoming?: { socket?: { remoteAddress?: string } } } | undefined;
  return env?.incoming?.socket?.remoteAddress;
}

function escapeHtml(text: string): string {
  return text.replace(/[&<>"']/g, (ch) => `&#${ch.charCodeAt(0)};`);
}

const LOGIN_CSS = `
:root{color-scheme:light dark;--bg:#fafaf7;--fg:#1d1d1b;--muted:#6b6b66;--line:#e2e1db;--card:#fff;--accent:#2f6f5e;--bad:#b3261e}
@media (prefers-color-scheme:dark){:root{--bg:#161615;--fg:#ecebe6;--muted:#9c9b94;--line:#2c2c2a;--card:#1f1f1d;--accent:#7fc4ad;--bad:#f2867c}}
*{box-sizing:border-box}body{margin:0;background:var(--bg);color:var(--fg);font:16px/1.45 system-ui,-apple-system,"Segoe UI",sans-serif}
main{max-width:360px;margin:12vh auto 0;padding:0 16px}h1{font-size:22px;margin:0 0 16px}
form{background:var(--card);border:1px solid var(--line);border-radius:12px;padding:16px;display:grid;gap:12px}
label{display:grid;gap:4px;font-size:14px;color:var(--muted)}input{font:inherit;padding:10px;border:1px solid var(--line);border-radius:8px;background:var(--bg);color:var(--fg)}
button{font:inherit;padding:10px;border:0;border-radius:8px;background:var(--accent);color:var(--bg);cursor:pointer}.error{color:var(--bad);margin:0}
`;

function loginPage(error: string): string {
  const message = error ? `<p class="error" role="alert">${escapeHtml(error)}</p>` : '';
  return (
    '<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">' +
    '<title>relay board - login</title><link rel="stylesheet" href="/login.css"></head><body><main><h1>relay board</h1>' +
    `<form method="post" action="/login">${message}` +
    '<label>Name<input name="name" autocomplete="username" required></label>' +
    '<label>Password<input name="password" type="password" autocomplete="current-password" required></label>' +
    '<button type="submit">Log in</button></form></main></body></html>'
  );
}

/** True when the request came over HTTPS (directly or through a trusted proxy). */
function isHttps(c: Context, config: BoardConfig, remote: string | undefined): boolean {
  if (new URL(c.req.url).protocol === 'https:') return true;
  return isTrustedProxy(config, remote) && firstValue(c.req.header('x-forwarded-proto')) === 'https';
}

function hasControlCharacter(text: string): boolean {
  for (let i = 0; i < text.length; i++) {
    const code = text.charCodeAt(i);
    if (code < 32 || code === 127) return true;
  }
  return false;
}

/** First entry of a forwarded header that may be a list ("https, http"). */
function firstValue(header: string | undefined): string | undefined {
  return header?.split(',')[0]?.trim() || undefined;
}

/** The client behind a trusted proxy (last X-Forwarded-For entry), else the socket. */
function clientAddress(c: Context, config: BoardConfig, remote: string | undefined): string {
  if (isTrustedProxy(config, remote)) {
    const last = c.req.header('x-forwarded-for')?.split(',').pop()?.trim();
    if (last) return last;
  }
  return remote ?? '?';
}

/** The board's own address that a POST's Origin must match. */
function ownOrigins(c: Context, config: BoardConfig, remote: string | undefined): string[] {
  if (config.origin) return [config.origin];
  const url = new URL(c.req.url);
  const origins = [url.origin];
  if (isTrustedProxy(config, remote)) {
    const host = firstValue(c.req.header('x-forwarded-host')) ?? url.host;
    const proto = firstValue(c.req.header('x-forwarded-proto')) ?? url.protocol.replace(':', '');
    origins.push(`${proto}://${host}`);
  }
  return origins;
}

export function createApp(deps: AppDeps): Hono<BoardEnv> {
  const { config } = deps;
  const remoteOf = deps.remoteAddress ?? defaultRemoteAddress;
  const limiter = new LoginLimiter();
  const app = new Hono<BoardEnv>();

  // Security headers on every answer; API answers are never cached.
  app.use('*', async (c, next) => {
    await next();
    c.header('Content-Security-Policy', CSP);
    c.header('X-Frame-Options', 'DENY');
    c.header('X-Content-Type-Options', 'nosniff');
    // Not "no-referrer": with it, browsers send "Origin: null" on form posts,
    // and the Origin check would refuse the board's own login form.
    c.header('Referrer-Policy', 'same-origin');
    c.header('Cross-Origin-Opener-Policy', 'same-origin');
    if (c.req.path.startsWith('/api/') || c.req.path === '/login') c.header('Cache-Control', 'no-store');
  });

  app.get('/health', (c) => c.text('ok'));
  app.get('/login.css', (c) => c.body(LOGIN_CSS, 200, { 'Content-Type': 'text/css; charset=utf-8' }));

  // Every POST, the login included, must come from the board's own page.
  app.use('*', async (c, next) => {
    if (c.req.method !== 'GET' && c.req.method !== 'HEAD') {
      const origin = c.req.header('origin');
      if (!origin || !ownOrigins(c, config, remoteOf(c)).includes(origin)) {
        return c.json({ error: 'This request did not come from the board page (Origin check).' }, 403);
      }
    }
    await next();
  });

  if (config.auth === 'password') {
    app.get('/login', (c) => c.html(loginPage('')));
    const loginBodyLimit = bodyLimit({ maxSize: 16 * 1024, onError: (c) => c.text('Too large.', 413) });
    app.post('/login', loginBodyLimit, async (c) => {
      const form = await c.req.parseBody();
      const name = (typeof form.name === 'string' ? form.name : '').slice(0, 200);
      const password = (typeof form.password === 'string' ? form.password : '').slice(0, 1000);
      const key = `${clientAddress(c, config, remoteOf(c))}|${name.trim().toLowerCase()}`;
      if (limiter.blocked(key)) {
        return c.html(loginPage('Too many failed logins. Try again in 15 minutes.'), 429);
      }
      // Count the attempt before the slow check, so parallel tries count too.
      limiter.fail(key);
      const user = await checkPassword(config, name, password);
      if (!user) {
        return c.html(loginPage('Wrong name or password.'), 401);
      }
      limiter.reset(key);
      setCookie(c, SESSION_COOKIE, createSessionToken(user, config.secret), {
        httpOnly: true,
        sameSite: 'Strict',
        secure: isHttps(c, config, remoteOf(c)),
        path: '/',
        maxAge: SESSION_HOURS * 3600,
      });
      return c.redirect('/', 303);
    });
  }

  // Who is asking: the session cookie, or the header of a trusted proxy.
  app.use('*', async (c, next) => {
    let name: string | null = null;
    if (config.auth === 'password') {
      name = readSessionToken(getCookie(c, SESSION_COOKIE), config.secret);
      // A person removed from RELAY_BOARD_USERS loses access at once.
      if (name && !config.users.has(name)) name = null;
    } else if (isTrustedProxy(config, remoteOf(c))) {
      const header = c.req.header(config.proxyUserHeader)?.trim();
      if (header && header.length <= 200 && !hasControlCharacter(header)) name = header.toLowerCase();
    }
    if (!name) {
      if (c.req.path.startsWith('/api/') || c.req.method !== 'GET') return c.json({ error: 'Log in first.' }, 401);
      if (config.auth === 'password') return c.redirect('/login', 302);
      return c.text('Log in through the login proxy.', 401);
    }
    c.set('person', { name, role: roleOf(config, name) });
    await next();
  });

  app.post('/logout', (c) => {
    deleteCookie(c, SESSION_COOKIE, { path: '/' });
    return c.redirect(config.auth === 'password' ? '/login' : '/', 303);
  });

  // Only maintainers act: every request that is not a GET or HEAD, on every
  // path (logout is above and open to everyone logged in).
  const maintainersOnly: MiddlewareHandler<BoardEnv> = async (c, next) => {
    if (c.req.method !== 'GET' && c.req.method !== 'HEAD' && c.get('person').role !== 'maintainer') {
      return c.json({ error: 'Only maintainers may do this.' }, 403);
    }
    await next();
  };
  app.use('*', maintainersOnly);

  app.get('/api/me', (c) => {
    const person = c.get('person');
    return c.json({ name: person.name, role: person.role, auth: config.auth });
  });

  if (deps.state) {
    registerEvents(app, deps.state);
    registerSpec(app, { state: deps.state, repo: config.repo });
    registerDiff(app, { state: deps.state, repo: config.repo });
    registerChecks(app, config.repo);
  }
  if (deps.actions) registerActions(app, deps.actions);
  deps.extend?.(app);

  // The built page, only after login: its files and index.html for every
  // other path (the page has its own navigation).
  if (deps.staticRoot) {
    const root = deps.staticRoot;
    app.use('/assets/*', serveStatic({ root }));
    app.get('*', async (c, next) => {
      if (c.req.path.startsWith('/api/') || c.req.path.startsWith('/assets/')) return next();
      const html = await readFile(join(root, 'index.html'), 'utf8').catch(() => null);
      if (html === null) return c.text('The board page is not built yet: run "npm run build" in board/.', 503);
      c.header('Cache-Control', 'no-store');
      return c.html(html);
    });
  }
  return app;
}
