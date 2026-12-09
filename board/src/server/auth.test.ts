// Tests for session tokens and the limit on failed logins.
import { describe, expect, it } from 'vitest';
import { LoginLimiter, createSessionToken, readSessionToken } from './auth.ts';

const secret = 's'.repeat(32);

describe('session tokens', () => {
  it('round-trips a name', () => {
    expect(readSessionToken(createSessionToken('ann', secret), secret)).toBe('ann');
  });

  it('rejects a changed token, another secret and an expired token', () => {
    const token = createSessionToken('ann', secret);
    const [payload, mac] = token.split('.');
    const forged = Buffer.from(JSON.stringify({ name: 'mallory', exp: Date.now() + 1e6 })).toString('base64url');
    expect(readSessionToken(`${forged}.${mac}`, secret)).toBeNull();
    expect(readSessionToken(`${payload}.x${mac}`, secret)).toBeNull();
    expect(readSessionToken(token, 'o'.repeat(32))).toBeNull();
    expect(readSessionToken(createSessionToken('ann', secret, 0), secret)).toBeNull();
    expect(readSessionToken(undefined, secret)).toBeNull();
    expect(readSessionToken('garbage', secret)).toBeNull();
  });
});

describe('LoginLimiter', () => {
  it('blocks after the limit and forgets after the window', () => {
    const limiter = new LoginLimiter(3, 1000);
    for (let i = 0; i < 3; i++) {
      expect(limiter.blocked('k', 0)).toBe(false);
      limiter.fail('k', 0);
    }
    expect(limiter.blocked('k', 10)).toBe(true);
    expect(limiter.blocked('other', 10)).toBe(false);
    expect(limiter.blocked('k', 2000)).toBe(false);
  });
});
