// Tests for the board configuration: defaults and the refusals to start.
import { describe, expect, it } from 'vitest';
import bcrypt from 'bcryptjs';
import { ConfigError, loadConfig, normalizeAddress } from './config.ts';

const hash = bcrypt.hashSync('secret', 4);
const secret = 'x'.repeat(32);

describe('loadConfig', () => {
  it('refuses to start without RELAY_BOARD_AUTH', () => {
    expect(() => loadConfig({})).toThrow(ConfigError);
    expect(() => loadConfig({})).toThrow(/RELAY_BOARD_AUTH is not set/);
  });

  it('refuses proxy mode without a trusted proxy', () => {
    expect(() => loadConfig({ RELAY_BOARD_AUTH: 'proxy' })).toThrow(/RELAY_BOARD_TRUSTED_PROXY/);
  });

  it('refuses password mode without users or with a short secret', () => {
    expect(() => loadConfig({ RELAY_BOARD_AUTH: 'password', RELAY_BOARD_SECRET: secret })).toThrow(/RELAY_BOARD_USERS/);
    expect(() =>
      loadConfig({ RELAY_BOARD_AUTH: 'password', RELAY_BOARD_USERS: `ann:${hash}`, RELAY_BOARD_SECRET: 'short' }),
    ).toThrow(/at least 32 characters/);
  });

  it('refuses a user entry that is not name:bcrypt-hash', () => {
    expect(() =>
      loadConfig({ RELAY_BOARD_AUTH: 'password', RELAY_BOARD_USERS: 'ann:plaintext', RELAY_BOARD_SECRET: secret }),
    ).toThrow(/not "name:bcrypt-hash"/);
  });

  it('has safe defaults and warns when nobody is a maintainer', () => {
    const config = loadConfig({ RELAY_BOARD_AUTH: 'password', RELAY_BOARD_USERS: `Ann:${hash}`, RELAY_BOARD_SECRET: secret }, '/repo');
    expect(config.bind).toBe('127.0.0.1');
    expect(config.port).toBe(8080);
    expect(config.repo).toBe('/repo');
    expect(config.relayCmd).toEqual(['pwsh', '-NoProfile', '-File', 'scripts/relay.ps1']);
    expect(config.proxyUserHeader).toBe('x-forwarded-email');
    expect(config.refreshSeconds).toBe(10);
    expect(config.users.get('ann')).toBe(hash);
    expect(config.warnings.join(' ')).toMatch(/RELAY_BOARD_MAINTAINERS is empty/);
  });

  it('reads proxy settings and maintainers', () => {
    const config = loadConfig({
      RELAY_BOARD_AUTH: 'proxy',
      RELAY_BOARD_TRUSTED_PROXY: '10.0.0.5, ::ffff:10.0.0.6',
      RELAY_BOARD_MAINTAINERS: 'Ann@Example.com,bob',
      RELAY_BOARD_PORT: '9000',
      RELAY_BOARD_BIND: '0.0.0.0',
    });
    expect(config.trustedProxies).toEqual(['10.0.0.5', '10.0.0.6']);
    expect(config.maintainers).toEqual(['ann@example.com', 'bob']);
    expect(config.port).toBe(9000);
    expect(config.warnings).toEqual([]);
  });

  it('refuses a bad port', () => {
    expect(() => loadConfig({ RELAY_BOARD_AUTH: 'proxy', RELAY_BOARD_TRUSTED_PROXY: '1.2.3.4', RELAY_BOARD_PORT: 'x' })).toThrow(/RELAY_BOARD_PORT/);
  });

  it('normalizes IPv4 addresses on IPv6 sockets', () => {
    expect(normalizeAddress('::ffff:127.0.0.1')).toBe('127.0.0.1');
    expect(normalizeAddress('::1')).toBe('::1');
  });
});
