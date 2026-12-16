# relay on a server

This folder runs relay's queue on a Linux server without a chat session or a
person at the keyboard (spec 004). A systemd timer starts one container every
five minutes; the container runs `relay queue run` (at most one job) and then
writes the static dashboard. People still decide everything that matters, see
[What a person still does](#what-a-person-still-does).

| File | What it is |
| --- | --- |
| `Dockerfile` | Image `relay-runner`: PowerShell, git, the GitHub CLI and the agent CLIs you name, running as user `relay` (uid 10001), not root. |
| `relay-queue.service` | One run: `docker run ... relay-runner queue run`, then the dashboard. |
| `relay-queue.timer` | Starts the service five minutes after the last run ended. |
| `relay-intake.service` | One evening of ticket research: `docker run ... relay-runner intake run`, stopped after six hours. |
| `relay-intake.timer` | Starts that service every evening at 21:00. |

The live board (spec 005, `docs/BOARD.md`) can run next to it; this setup
alone gives you the static page from `relay dashboard`.

## Step by step on a fresh server

The commands assume Debian or Ubuntu, Docker installed
(`docker run hello-world` works) and the repository `acme/shop` with relay
already installed and committed (`install.ps1`, `relay.config.json`).

1. **A folder for the repository and its worktrees.** relay creates worktrees
   next to the repository, so mount the parent folder:

   ```bash
   sudo mkdir -p /srv/relay
   # a private repository needs credentials here, e.g. a token in the URL prompt
   sudo git clone https://github.com/acme/shop.git /srv/relay/repo
   sudo chown -R 10001:10001 /srv/relay
   ```

   The image expects the repository at `/work/repo` (`/srv/relay/repo` on the
   host).

2. **Build the image** from a checkout of the relay repository. Name the
   agent CLIs that `relay.config.json` uses (`claude`, `copilot` or both):

   ```bash
   docker build -f server/Dockerfile -t relay-runner --build-arg AGENT_CLIS="claude" server
   ```

   The server mode is documented for Claude Code. Whether Copilot CLI can run
   with a machine token, and which licence that needs, is still open
   (spec 004, Open questions).

3. **Secrets in an env file outside the repository**, readable by root only:

   ```bash
   sudo install -d -m 700 /etc/relay
   sudo install -m 600 /dev/null /etc/relay/relay.env
   sudo editor /etc/relay/relay.env
   ```

   ```ini
   # Agent API key (Claude Code)
   ANTHROPIC_API_KEY=...
   # GitHub token with the least rights the run needs: a fine-grained token
   # for this one repository with Contents (read and write), Pull requests
   # (read and write) and Issues (read and write, for the question channel).
   # (A token for an organisation's repository may need the organisation's approval.)
   GH_TOKEN=...
   # Claude Code cannot update itself as a non-root user; do not try
   DISABLE_AUTOUPDATER=1
   # Author of the commits relay makes
   GIT_AUTHOR_NAME=relay bot
   GIT_AUTHOR_EMAIL=relay@example.org
   GIT_COMMITTER_NAME=relay bot
   GIT_COMMITTER_EMAIL=relay@example.org
   ```

   relay never stores these values. Do not put them into `relay.config.json`
   or the repository. relay runs `notify.command` without a shell, so `$VAR`
   in it is not expanded: a value from this file reaches the command only if
   the command reads that environment variable itself (for example a small
   script on the image or the volume that reads `NTFY_TOKEN`).

4. **Configure the run** in `relay.config.json` of the repository (commit it):
   `budget` (limits per run), `gates` (paths that wait for a person),
   `notify` (`command`, `answerHours`, `maintainers`). See the README of
   relay for every key and its default. Example for push messages with ntfy:

   ```json
   "notify": { "command": "curl -s -d @- https://ntfy.sh/relay-7f3c9a1e5b2d48c6a0e4", "answerHours": 12 }
   ```

   On ntfy.sh the topic name is the password: anyone who knows it reads the
   messages (question texts, branch names). `relay.config.json` is committed,
   so on a public repository everybody sees it. Use a long random topic, or a
   self-hosted or authenticated ntfy with the token in a script that reads it
   from the environment.

5. **Install the timer:**

   ```bash
   sudo cp server/relay-queue.service server/relay-queue.timer /etc/systemd/system/
   sudo systemctl daemon-reload
   sudo systemctl enable --now relay-queue.timer
   ```

   Adjust the paths in the service file if you chose other folders.

6. **Queue a job** (an approved spec, merged to `main`):

   ```bash
   docker run --rm --env-file /etc/relay/relay.env -v /srv/relay:/work relay-runner queue add 004,007 -Branch mvp
   docker run --rm --env-file /etc/relay/relay.env -v /srv/relay:/work relay-runner queue
   ```

   Within five minutes the timer starts the job. Follow it with
   `journalctl -u relay-queue.service -f`, in the job's GitHub issue
   ("relay: mvp 004,007"), and on the dashboard
   (`/srv/relay/dashboard/index.html`; serve it with a password, see
   `docs/AUTOPILOT.md#dashboard`, or use the board from `docs/BOARD.md`).

## Ticket intake in the evening

`relay-intake.service` and `relay-intake.timer` run `relay intake run`
(unattended research from tickets, see [docs/INTAKE.md](../docs/INTAKE.md))
in the same image, with the same env file and work folder:

```bash
sudo cp server/relay-intake.service server/relay-intake.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now relay-intake.timer
```

Configure `intake` in `relay.config.json` of the repository first and try one
ticket by hand:

```bash
docker run --rm --env-file /etc/relay/relay.env -v /srv/relay:/work relay-runner intake
docker run --rm --env-file /etc/relay/relay.env -v /srv/relay:/work relay-runner intake run -Ticket issues:11
```

Intake and the queue never work at the same time (relay's lock); the timer
that comes second starts nothing and tries again at its next turn. The
GitHub token needs Issues (read, and write for the comment and the label).

**Copilot CLI on a server.** According to GitHub's documentation, Copilot
CLI takes its token from `COPILOT_GITHUB_TOKEN` (then `GH_TOKEN`, then
`GITHUB_TOKEN`). It accepts a fine-grained personal access token of a
personal account with the Copilot Requests permission; classic tokens
(`ghp_...`) are ignored, and a token cannot belong to an organisation. So
the token is a person's, or a machine user's with its own Copilot seat:

```ini
COPILOT_GITHUB_TOKEN=github_pat_...
```

Build the image with `--build-arg AGENT_CLIS="copilot"`. This is taken from
the documentation (docs/research/007-ticket-intake.md) and not yet confirmed
by a real run on a server.

## If a run was killed

Every `docker run` gets its own host name. When a run is killed (reboot,
out of memory, `systemctl stop`), its lock (`.relay/autopilot-<branch>.lock`)
and its queue job (`running`) look like a run on another machine, and relay
treats them as active for `autopilot.staleLockHours` (default 24 hours): each
timer run only prints "nothing started". To go on earlier, remove the lock
file under `/srv/relay/repo/.relay/` and set the job's `state` back to
`waiting` in `.relay/queue.json`, or set `autopilot.staleLockHours` lower for
server use (more than your longest task). relay has no command to reset a job
yet.

## What a person still does

- **Approve the spec** before it is queued (`**Status:** approved`, on `main`).
- **Open gates**: a task that touches a gated path waits. Comment
  `/relay approve 004-t2` in the job's issue or run `relay approve 004-t2`.
  Gates never open by themselves.
- **Answer questions**: `/relay answer 004-t2 <text>`, or let the
  recommendation stand after `notify.answerHours`.
- **Stop**: `/relay stop` in the issue, or on the server
  `docker run --rm --env-file /etc/relay/relay.env -v /srv/relay:/work relay-runner stop`;
  the run stops before its next task. The same with `stop -Clear` lets it go on.
- **Merge** the pull request of the integration branch into `main`.

## Security

- Every run is a new container with only `/srv/relay` mounted, no Docker
  socket and a user without root.
- The agents run the commands in `shellAllow` without asking. Limit outbound
  network where you can (a firewall or proxy that allows the package
  registry, GitHub and the agent API only).
- The token can write to one repository. Branch protection on `main` keeps
  merges with a person; relay never pushes to `main` in a run.
- The dashboard shows code state, questions and logs: never serve it without
  a login.

## Manual check (spec 004, task 6)

On a fresh server: the image builds, a queued job runs, the dashboard updates,
and a gate comment reaches the phone.
