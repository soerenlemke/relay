// Board configuration from environment variables (docs/BOARD.md lists them).
// loadConfig() throws a ConfigError with a message for people when the board
// must not start: no login mode, password mode without users or secret, proxy
// mode without a trusted proxy. The board is never reachable without a login.

export type AuthMode = 'password' | 'proxy';

export interface BoardConfig {
  bind: string;
  port: number;
  /** Repository relay works in; relay commands run with this as working folder. */
  repo: string;
  /** relay command as program and arguments, e.g. ['pwsh', '-NoProfile', '-File', 'scripts/relay.ps1']. */
  relayCmd: string[];
  auth: AuthMode;
  /** name -> bcrypt hash (password mode). Names are compared case-insensitively. */
  users: Map<string, string>;
  proxyUserHeader: string;
  /** Socket addresses whose user header is believed (proxy mode). */
  trustedProxies: string[];
  /** Names or emails (lower case) that may act. Everyone else is a viewer. */
  maintainers: string[];
  /** Signs the session cookie (password mode). */
  secret: string;
  /** Seconds between relay state calls. */
  refreshSeconds: number;
  /** Public address of the board (scheme://host[:port]) for the Origin check; null: the request's own address. */
  origin: string | null;
  /** Things worth a line in the log at start (e.g. nobody is a maintainer). */
  warnings: string[];
}

export class ConfigError extends Error {}

type Env = Record<string, string | undefined>;

export const DEFAULT_RELAY_CMD = 'pwsh -NoProfile -File scripts/relay.ps1';

function list(value: string | undefined): string[] {
  return (value ?? '')
    .split(/[,\s]+/)
    .map((item) => item.trim())
    .filter((item) => item.length > 0);
}

function parseUsers(value: string | undefined): Map<string, string> {
  const users = new Map<string, string>();
  for (const entry of list(value)) {
    const at = entry.indexOf(':');
    const name = entry.slice(0, at).trim();
    const hash = entry.slice(at + 1).trim();
    if (at <= 0 || !/^\$2[aby]\$\d{2}\$[./A-Za-z0-9]{53}$/.test(hash)) {
      throw new ConfigError(
        `RELAY_BOARD_USERS: "${at > 0 ? name.slice(0, 40) : entry.slice(0, 20)}" is not "name:bcrypt-hash". ` +
          'Create a hash with: node -e "console.log(require(\'bcryptjs\').hashSync(process.argv[1], 12))" \'your password\'',
      );
    }
    users.set(name.toLowerCase(), hash);
  }
  return users;
}

function parseOrigin(value: string | undefined): string | null {
  if (!value) return null;
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new ConfigError(`RELAY_BOARD_ORIGIN is not an address like https://relay.example.org: ${value}`);
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') {
    throw new ConfigError(`RELAY_BOARD_ORIGIN must start with http:// or https://: ${value}`);
  }
  return url.origin;
}

export function loadConfig(env: Env, cwd: string = process.cwd()): BoardConfig {
  const auth = env.RELAY_BOARD_AUTH;
  if (auth !== 'password' && auth !== 'proxy') {
    throw new ConfigError(
      'RELAY_BOARD_AUTH is not set. The board never runs without a login: set it to "password" ' +
        '(users in RELAY_BOARD_USERS) or "proxy" (a login proxy in front, RELAY_BOARD_TRUSTED_PROXY). See docs/BOARD.md.',
    );
  }

  const port = Number(env.RELAY_BOARD_PORT ?? '8080');
  if (!Number.isInteger(port) || port < 1 || port > 65535) {
    throw new ConfigError(`RELAY_BOARD_PORT must be a port number (1-65535): ${env.RELAY_BOARD_PORT}`);
  }
  const refreshSeconds = Number(env.RELAY_BOARD_REFRESH ?? '10');
  if (!Number.isFinite(refreshSeconds) || refreshSeconds < 2) {
    throw new ConfigError(`RELAY_BOARD_REFRESH must be a number of seconds, at least 2: ${env.RELAY_BOARD_REFRESH}`);
  }

  const relayCmd = list(env.RELAY_CMD || DEFAULT_RELAY_CMD);
  const users = parseUsers(env.RELAY_BOARD_USERS);
  const trustedProxies = list(env.RELAY_BOARD_TRUSTED_PROXY).map(normalizeAddress);
  const secret = env.RELAY_BOARD_SECRET ?? '';
  const maintainers = list(env.RELAY_BOARD_MAINTAINERS).map((name) => name.toLowerCase());

  if (auth === 'password') {
    if (users.size === 0) {
      throw new ConfigError('RELAY_BOARD_AUTH=password needs at least one user in RELAY_BOARD_USERS (name:bcrypt-hash).');
    }
    if (secret.length < 32) {
      throw new ConfigError('RELAY_BOARD_AUTH=password needs RELAY_BOARD_SECRET with at least 32 characters (signs the session cookie).');
    }
  } else if (trustedProxies.length === 0) {
    throw new ConfigError(
      'RELAY_BOARD_AUTH=proxy needs RELAY_BOARD_TRUSTED_PROXY: the address(es) of the login proxy whose user header is believed.',
    );
  }

  const warnings: string[] = [];
  if (maintainers.length === 0) {
    warnings.push('RELAY_BOARD_MAINTAINERS is empty: everyone is a viewer and nobody can act on the board.');
  }

  return {
    bind: env.RELAY_BOARD_BIND || '127.0.0.1',
    port,
    repo: env.RELAY_REPO || cwd,
    relayCmd,
    auth,
    users,
    proxyUserHeader: (env.RELAY_BOARD_PROXY_USER_HEADER || 'X-Forwarded-Email').toLowerCase(),
    trustedProxies,
    maintainers,
    secret,
    refreshSeconds,
    origin: parseOrigin(env.RELAY_BOARD_ORIGIN),
    warnings,
  };
}

/** "::ffff:10.0.0.1" (IPv4 on an IPv6 socket) -> "10.0.0.1". */
export function normalizeAddress(address: string): string {
  const trimmed = address.trim().toLowerCase();
  return trimmed.startsWith('::ffff:') && trimmed.includes('.') ? trimmed.slice(7) : trimmed;
}
