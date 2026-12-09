// Login and roles: signed session cookies (password mode), the user header
// of a trusted proxy (proxy mode), a limit on failed logins, and the role of
// a person (maintainer or viewer).

import { createHmac, timingSafeEqual } from 'node:crypto';
import bcrypt from 'bcryptjs';
import type { BoardConfig } from './config.ts';
import { normalizeAddress } from './config.ts';

export type Role = 'maintainer' | 'viewer';

export interface Person {
  name: string;
  role: Role;
}

export const SESSION_COOKIE = 'relay_board';
export const SESSION_HOURS = 12;

function sign(payload: string, secret: string): string {
  return createHmac('sha256', secret).update(payload).digest('base64url');
}

/** A token "<base64url JSON>.<HMAC>" that names the person and expires. */
export function createSessionToken(name: string, secret: string, now: number = Date.now()): string {
  const payload = Buffer.from(JSON.stringify({ name, exp: now + SESSION_HOURS * 3600_000 })).toString('base64url');
  return `${payload}.${sign(payload, secret)}`;
}

/** The name in a valid, unexpired token, else null. */
export function readSessionToken(token: string | undefined, secret: string, now: number = Date.now()): string | null {
  if (!token) return null;
  const dot = token.indexOf('.');
  if (dot <= 0) return null;
  const payload = token.slice(0, dot);
  const given = Buffer.from(token.slice(dot + 1));
  const expected = Buffer.from(sign(payload, secret));
  if (given.length !== expected.length || !timingSafeEqual(given, expected)) return null;
  try {
    const data = JSON.parse(Buffer.from(payload, 'base64url').toString('utf8')) as { name?: unknown; exp?: unknown };
    if (typeof data.name !== 'string' || typeof data.exp !== 'number' || data.exp < now) return null;
    return data.name;
  } catch {
    return null;
  }
}

// Compared against for unknown names, with the same cost as the configured
// hashes, so a wrong name takes as long as a wrong password (no user
// enumeration by timing). One hash per cost, made when first needed.
const dummyHashes = new Map<number, string>();

function dummyHash(config: BoardConfig): string {
  const first = config.users.values().next().value ?? '';
  const cost = Number(first.slice(4, 6)) || 12;
  let hash = dummyHashes.get(cost);
  if (!hash) {
    hash = bcrypt.hashSync('relay-board-no-such-user', cost);
    dummyHashes.set(cost, hash);
  }
  return hash;
}

/** The stored name when the password fits, else null. */
export async function checkPassword(config: BoardConfig, name: string, password: string): Promise<string | null> {
  const key = name.trim().toLowerCase();
  const hash = config.users.get(key);
  const ok = await bcrypt.compare(password, hash ?? dummyHash(config));
  return ok && hash ? key : null;
}

export function roleOf(config: BoardConfig, name: string): Role {
  return config.maintainers.includes(name.toLowerCase()) ? 'maintainer' : 'viewer';
}

export function isTrustedProxy(config: BoardConfig, address: string | undefined): boolean {
  return !!address && config.trustedProxies.includes(normalizeAddress(address));
}

/**
 * Failed logins per key (address and name): after `limit` failures within
 * `windowMs` the key is blocked until the window has passed.
 */
export class LoginLimiter {
  private failures = new Map<string, { count: number; first: number }>();
  private readonly limit: number;
  private readonly windowMs: number;

  constructor(limit = 10, windowMs = 15 * 60_000) {
    this.limit = limit;
    this.windowMs = windowMs;
  }

  blocked(key: string, now: number = Date.now()): boolean {
    const entry = this.failures.get(key);
    if (!entry) return false;
    if (now - entry.first > this.windowMs) {
      this.failures.delete(key);
      return false;
    }
    return entry.count >= this.limit;
  }

  /**
   * Counts an attempt. Called before the (slow) password check, so parallel
   * requests count too; a successful login calls reset().
   */
  fail(key: string, now: number = Date.now()): void {
    const entry = this.failures.get(key);
    if (!entry || now - entry.first > this.windowMs) this.failures.set(key, { count: 1, first: now });
    else entry.count += 1;
    // Keep the map small: forget expired entries, and the oldest when still too many.
    if (this.failures.size > 10_000) {
      for (const [k, v] of this.failures) if (now - v.first > this.windowMs) this.failures.delete(k);
      for (const k of this.failures.keys()) {
        if (this.failures.size <= 10_000) break;
        this.failures.delete(k);
      }
    }
  }

  reset(key: string): void {
    this.failures.delete(key);
  }
}
