# relay board: live and clickable, for teams

`board/` is a small web service that shows the state of a relay repository
live and lets people act on it with a click. It runs next to the relay
runner (server mode, [AUTOPILOT.md](AUTOPILOT.md#server-mode)): locally, on a
server or inside a company network. It holds no logic of its own: every
button is a relay command (`relay queue add`, `queue run`, `stop`, `approve`,
`answer`, `spec-approve`), so the board, the command line and the question
channel in the job's GitHub issue always agree.

The static page from `relay dashboard` stays for people without Node.

## What it shows and does

| Tab | Shows | Buttons (maintainers) |
| --- | --- | --- |
| Overview | "Run on mvp: spec 051, task 4 of 12, since 07:40" or "Idle", the emergency brake and its state, the queue, counts (tasks done, specs in progress, waiting for you), the last log lines, CI runs, the pull request link | Emergency stop (asks first) and Clear stop, Run now, Add specs |
| Inbox (with a count) | Gates that wait, with the files that tripped them; open questions with their recommendation; "Done today" with who did it | Approve a gate (asks first), Accept recommendation, Answer |
| Specs | Every spec with its progress, filter by group (in progress, approved, draft, done), search by title; one spec with its status, tasks, acceptance items, open questions and the full text | For a draft: the decision box (prefilled with "All open questions with their recommendation") and Approve spec |
| Results | Per spec with finished tasks: commit, rounds and minutes (run record), the diff of each task, the "Try it" checklist from the `(manual)` items, the pull request | Tick a manual check |

A dot next to the repository name shows whether the live connection is up;
the page reconnects by itself. The board reads `relay state -Json` (fields in
[board/STATE.md](../board/STATE.md)) every `RELAY_BOARD_REFRESH` seconds, at
once after an action, and when relay's files in `.relay/` or `.git/refs/`
change.

## Roles

Everyone who is logged in sees everything. Only maintainers
(`RELAY_BOARD_MAINTAINERS`) act: every request that changes something is
checked for the session, the role and the `Origin` of the page. Nobody is a
maintainer by default; the board warns at start when the list is empty.

## Settings

All settings are environment variables. The board refuses to start without
a login mode, and in proxy mode without a trusted proxy.

| Variable | Default | Meaning |
| --- | --- | --- |
| `RELAY_BOARD_AUTH` | none (required) | `password` (users below) or `proxy` (a login proxy in front, e.g. oauth2-proxy). |
| `RELAY_BOARD_BIND` | `127.0.0.1` | Address the board listens on. In Docker the board listens on all addresses inside the container and this decides the host side of the port mapping. |
| `RELAY_BOARD_PORT` | `8080` | Port. |
| `RELAY_BOARD_USERS` | none | `password` mode: `name:bcrypt-hash` entries separated by commas. Names are not case-sensitive. |
| `RELAY_BOARD_SECRET` | none | `password` mode: at least 32 characters; signs the session cookie. Changing it logs everybody out. |
| `RELAY_BOARD_PROXY_USER_HEADER` | `X-Forwarded-Email` | `proxy` mode: the header with the logged-in person. |
| `RELAY_BOARD_TRUSTED_PROXY` | none | Addresses of a proxy in front, separated by commas. `proxy` mode (required): only their user header is believed, from any other address it is ignored (401). Both modes: their `X-Forwarded-For`, `-Proto` and `-Host` count (login limit, `Secure` cookie, Origin check). |
| `RELAY_BOARD_MAINTAINERS` | none (nobody) | Names or emails that may act, separated by commas, not case-sensitive. |
| `RELAY_BOARD_REFRESH` | `10` | Seconds between state reads (at least 2). |
| `RELAY_BOARD_ORIGIN` | the request's own address | Public address of the board (`https://relay.example.org`) for the Origin check, when a proxy changes the host name. |
| `RELAY_REPO` | the current folder | The repository with relay installed. |
| `RELAY_CMD` | `pwsh -NoProfile -File scripts/relay.ps1` | How to start relay, split on spaces or commas (no quotes; a path with spaces needs a wrapper script); runs in `RELAY_REPO`. |
| `RELAY_BOARD_ENV_FILE` | `/etc/relay/board.env` | Compose only: the board's secrets file (`GH_TOKEN`, `RELAY_BOARD_SECRET`), optional. |
| `RELAY_WORK_DIR` | `/srv/relay` | Compose only: the folder shared with the runner, repository at `<folder>/repo`. |

Lists (users, proxies, maintainers) are separated by commas or spaces.

Make a password hash with Node (in `board/` after `npm ci`, or in the image):

```bash
node -e "console.log(require('bcryptjs').hashSync(process.argv[1], 12))" 'the password'
```

## Start it

Node 24 runs the server from TypeScript directly; the page is built once.

```bash
cd board
npm ci
npm run build
```

**Try it with the stub relay** (no repository needed; the stub answers with
the test state and changes it like relay would):

```bash
node --input-type=module -e "import { baseState } from './e2e/fixtures.ts'; import { writeFileSync } from 'node:fs'; writeFileSync('/tmp/relay-demo-state.json', JSON.stringify(baseState()))"
export RELAY_BOARD_AUTH=password
export RELAY_BOARD_USERS="me:$(node -e "console.log(require('bcryptjs').hashSync('secret', 12))")"
export RELAY_BOARD_SECRET="$(node -e "console.log(require('crypto').randomBytes(32).toString('hex'))")"
export RELAY_BOARD_MAINTAINERS=me
# RELAY_REPO only holds the board's own files here (.relay/board/: audit log, checks).
RELAY_CMD="node $PWD/src/server/testdata/relay-stub.mjs" RELAY_STUB_STATE=/tmp/relay-demo-state.json RELAY_REPO="$(mktemp -d)" npm start
# open http://127.0.0.1:8080 and log in as me / secret
```

**With a real repository** (relay installed, PowerShell 7 on the path):

```bash
RELAY_REPO=/path/to/your/repo npm start      # with the same RELAY_BOARD_* as above
```

For work on the page, `npm run dev` serves it with hot reload on port 5173
and sends `/api`, `/login` and `/logout` to a board on port 8080; start that
board with `RELAY_BOARD_ORIGIN=http://localhost:5173`.

## Setups

### One person, on the own machine

Password mode, bound to `127.0.0.1` (the default), as in "Start it" above.
Nothing is reachable from the network.

### A server, with HTTPS in front

The board listens on `127.0.0.1`; Caddy gets a certificate and forwards:

```caddyfile
relay.example.org {
	reverse_proxy 127.0.0.1:8080
}
```

Tell the board about the proxy, or it refuses the login (Origin check) and
counts every failed login as coming from Caddy:

```bash
RELAY_BOARD_ORIGIN=https://relay.example.org
RELAY_BOARD_TRUSTED_PROXY=127.0.0.1     # with Docker: the gateway address the board sees, e.g. 172.17.0.1
```

Caddy sends `X-Forwarded-For` and `X-Forwarded-Proto`; with the trusted
proxy set, the session cookie gets `Secure` and the login limit counts each
client's own address.

With Docker (Compose 2.24 or newer):

```bash
cp server/.env.example server/.env    # RELAY_BOARD_AUTH, USERS, MAINTAINERS; write each $ of a hash as $$
sudo install -D -m 600 /dev/null /etc/relay/board.env   # GH_TOKEN, RELAY_BOARD_SECRET
sudo COMPOSE_PROFILES=board docker compose -f server/compose.yaml up -d
```

The board shares `/srv/relay` with the runner (repository at
`/srv/relay/repo`, uid 10001). Its secrets file holds only what the board
needs (`GH_TOKEN` for `git fetch`, `RELAY_BOARD_SECRET`), never the agent API
keys of the runner. Without the profile the board does not start and no port
is open. The session cookie gets `Secure` when the request came over HTTPS
(directly, or `X-Forwarded-Proto: https` from a trusted proxy).

### A company: internal address, company login

- Set `RELAY_BOARD_BIND` to the internal address (Docker: in `server/.env`);
  `ss -ltn` should show the port on that address only.
- Put oauth2-proxy (or the company's login proxy) in front, set
  `RELAY_BOARD_AUTH=proxy`, and `RELAY_BOARD_TRUSTED_PROXY` to the address the
  board sees for the proxy. Behind Docker's port mapping that is the gateway
  of the Docker network (e.g. `172.17.0.1`), not the proxy's own address; any
  process on the host can then send the header. Safer: run oauth2-proxy as a
  Compose service on the same network with a fixed address and trust that.
- oauth2-proxy sends the email in `X-Forwarded-Email` when it forwards to
  the board (`--pass-user-headers`, on by default); put the maintainers' emails
  into `RELAY_BOARD_MAINTAINERS`. Everyone else in the company login sees the
  board without buttons.
- When the proxy changes the host name, set `RELAY_BOARD_ORIGIN` to the
  address people open.
- The limit on failed logins (password mode: 10 per address and name in 15
  minutes) uses the last `X-Forwarded-For` entry from a trusted proxy; make
  sure the proxy appends the client's address.

## Audit log

Every action, also a refused or failed one, is a line in
`.relay/board/audit.jsonl` of the repository: time, person, action, the relay
arguments, and the result (exit code or why it was refused). Ticks of manual
checks are stored in `.relay/board/checks.json` with person and time and are
logged as well. Both stay on the server (`.relay/` is not in git).

## What stays a human decision

The board makes these easier, not automatic:

- approving a spec (the decision on its open questions);
- opening a gate (`Approve` in the Inbox); gates never open by themselves;
- answering questions, or letting the recommendation stand;
- the emergency brake and clearing it;
- merging the pull request into `main`: the board only links to it;
- the manual checks ("Try it") before merging.

## Security notes and limits

- Never reachable without a login; `/health` answers without one and shows
  nothing else.
- Content Security Policy without inline scripts or styles, no framing,
  `nosniff`, `no-store` for API answers; spec text is shown as Markdown with
  raw HTML turned off.
- relay commands get their arguments as a list, never through a shell; the
  person is always the logged-in one (`-By`).
- `GET /api/diff/<sha>` serves only commits that relay state lists for the
  integration branch (the last 30), at most 1 MB.
- Logging out removes the cookie; a copied cookie stays valid until it expires
  (12 hours). Removing a user from `RELAY_BOARD_USERS` ends their access when
  the board restarts (their sessions then stop working at once).
- A gate's work is not committed yet, so the Inbox names the kept worktree on
  the server instead of showing a diff.
