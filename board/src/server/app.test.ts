// Tests for the HTTP app: login, rate limit, proxy header, roles, Origin
// check and security headers, through Hono's app.request().
import { describe, expect, it } from 'vitest';
import bcrypt from 'bcryptjs';
import { createApp } from './app.ts';
import { loadConfig } from './config.ts';

const hash = bcrypt.hashSync('right', 4);
const ORIGIN = 'http://localhost';

function passwordApp() {
  const config = loadConfig({
    RELAY_BOARD_AUTH: 'password',
    RELAY_BOARD_USERS: `ann:${hash},vic:${hash}`,
    RELAY_BOARD_SECRET: 'k'.repeat(40),
    RELAY_BOARD_MAINTAINERS: 'ann',
  });
  return createApp({
    config,
    remoteAddress: () => '192.0.2.10',
    // Routes a later part could add outside /api/ or with other methods.
    extend: (app) => {
      app.post('/board/act', (c) => c.text('acted'));
      app.delete('/api/thing', (c) => c.text('deleted'));
    },
  });
}

function proxyApp() {
  const config = loadConfig({
    RELAY_BOARD_AUTH: 'proxy',
    RELAY_BOARD_TRUSTED_PROXY: '10.0.0.5',
    RELAY_BOARD_MAINTAINERS: 'ann@example.com',
  });
  let remote = '10.0.0.5';
  const app = createApp({ config, remoteAddress: () => remote });
  return { app, setRemote: (address: string) => (remote = address) };
}

function login(app: ReturnType<typeof passwordApp>, name: string, password: string) {
  return app.request('/login', {
    method: 'POST',
    headers: { Origin: ORIGIN, 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ name, password }).toString(),
  });
}

async function sessionCookie(app: ReturnType<typeof passwordApp>, name: string): Promise<string> {
  const res = await login(app, name, 'right');
  const cookie = res.headers.get('set-cookie') ?? '';
  return cookie.split(';')[0] ?? '';
}

describe('password login', () => {
  it('answers 401 for a wrong password and 429 after 10 tries', async () => {
    const app = passwordApp();
    for (let i = 0; i < 10; i++) {
      const res = await login(app, 'ann', 'wrong');
      expect(res.status).toBe(401);
    }
    expect((await login(app, 'ann', 'wrong')).status).toBe(429);
    // Blocked also with the right password until the window has passed.
    expect((await login(app, 'ann', 'right')).status).toBe(429);
  });

  it('counts parallel wrong logins too', async () => {
    const app = passwordApp();
    const results = await Promise.all(Array.from({ length: 15 }, () => login(app, 'ann', 'wrong')));
    expect(results.filter((res) => res.status === 429).length).toBeGreaterThanOrEqual(5);
    expect((await login(app, 'ann', 'right')).status).toBe(429);
  });

  it('sets an HttpOnly, SameSite=Strict session cookie for the right password', async () => {
    const app = passwordApp();
    const res = await login(app, 'ANN', 'right');
    expect(res.status).toBe(303);
    const cookie = res.headers.get('set-cookie') ?? '';
    expect(cookie).toMatch(/^relay_board=/);
    expect(cookie).toMatch(/HttpOnly/);
    expect(cookie).toMatch(/SameSite=Strict/);
    const me = await app.request('/api/me', { headers: { Cookie: cookie.split(';')[0] ?? '' } });
    expect(await me.json()).toEqual({ name: 'ann', role: 'maintainer', auth: 'password' });
  });

  it('sends people without a session to the login page and API calls get 401', async () => {
    const app = passwordApp();
    const page = await app.request('/');
    expect(page.status).toBe(302);
    expect(page.headers.get('location')).toBe('/login');
    expect((await app.request('/api/me')).status).toBe(401);
    expect((await app.request('/api/me', { headers: { Cookie: 'relay_board=forged.token' } })).status).toBe(401);
  });

  it('refuses a login from a foreign page', async () => {
    const app = passwordApp();
    const res = await app.request('/login', {
      method: 'POST',
      headers: { Origin: 'https://evil.example', 'Content-Type': 'application/x-www-form-urlencoded' },
      body: 'name=ann&password=right',
    });
    expect(res.status).toBe(403);
  });
});

describe('roles and POST checks', () => {
  it('gives a viewer 403 on every POST', async () => {
    const app = passwordApp();
    const cookie = await sessionCookie(app, 'vic');
    const me = await app.request('/api/me', { headers: { Cookie: cookie } });
    expect(await me.json()).toMatchObject({ name: 'vic', role: 'viewer' });
    for (const path of ['/api/actions/stop', '/api/actions/queue-add', '/api/anything', '/board/act']) {
      const res = await app.request(path, { method: 'POST', headers: { Cookie: cookie, Origin: ORIGIN } });
      expect(res.status).toBe(403);
    }
    const del = await app.request('/api/thing', { method: 'DELETE', headers: { Cookie: cookie, Origin: ORIGIN } });
    expect(del.status).toBe(403);
    const asMaintainer = await app.request('/board/act', { method: 'POST', headers: { Cookie: await sessionCookie(app, 'ann'), Origin: ORIGIN } });
    expect(asMaintainer.status).toBe(200);
  });

  it('gives a POST with a foreign or missing Origin 403, also for a maintainer', async () => {
    const app = passwordApp();
    const cookie = await sessionCookie(app, 'ann');
    const foreign = await app.request('/api/actions/stop', { method: 'POST', headers: { Cookie: cookie, Origin: 'https://evil.example' } });
    expect(foreign.status).toBe(403);
    const missing = await app.request('/api/actions/stop', { method: 'POST', headers: { Cookie: cookie } });
    expect(missing.status).toBe(403);
  });

  it('lets a maintainer POST with the right Origin past the checks', async () => {
    const app = passwordApp();
    const cookie = await sessionCookie(app, 'ann');
    const res = await app.request('/api/nothing-here', { method: 'POST', headers: { Cookie: cookie, Origin: ORIGIN } });
    expect(res.status).toBe(404);
  });
});

describe('proxy login', () => {
  it('believes the user header from the trusted proxy only', async () => {
    const { app, setRemote } = proxyApp();
    const headers = { 'X-Forwarded-Email': 'Ann@Example.com' };
    const trusted = await app.request('/api/me', { headers });
    expect(await trusted.json()).toEqual({ name: 'ann@example.com', role: 'maintainer', auth: 'proxy' });
    setRemote('192.0.2.99');
    expect((await app.request('/api/me', { headers })).status).toBe(401);
    expect((await app.request('/', { headers })).status).toBe(401);
  });

  it('accepts the Origin the trusted proxy forwards', async () => {
    const { app } = proxyApp();
    const res = await app.request('/api/nothing-here', {
      method: 'POST',
      headers: {
        'X-Forwarded-Email': 'ann@example.com',
        'X-Forwarded-Proto': 'https',
        'X-Forwarded-Host': 'relay.example.org',
        Origin: 'https://relay.example.org',
      },
    });
    expect(res.status).toBe(404);
  });
});

describe('headers and health', () => {
  it('answers /health without login', async () => {
    const res = await passwordApp().request('/health');
    expect(res.status).toBe(200);
    expect(await res.text()).toBe('ok');
  });

  it('sends security headers and no-store for API answers', async () => {
    const res = await passwordApp().request('/api/me');
    expect(res.headers.get('content-security-policy')).toMatch(/script-src 'self'/);
    expect(res.headers.get('content-security-policy')).not.toMatch(/unsafe-inline/);
    expect(res.headers.get('x-frame-options')).toBe('DENY');
    expect(res.headers.get('x-content-type-options')).toBe('nosniff');
    expect(res.headers.get('cache-control')).toBe('no-store');
  });
});
