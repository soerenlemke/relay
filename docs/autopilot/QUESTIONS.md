# Autopilot questions

Open points from the unattended build of specs 004 and 005 on branch `board`.

- 004-t6: a run killed from outside (reboot, out of memory, `systemctl stop`) leaves its lock and its queue job `running`; each container has its own host name, so relay treats both as active for `autopilot.staleLockHours` (24 h). Documented in `server/README.md` with the manual way out; a `relay queue reset <id>` command (or a lock check that knows the container setup) would be a follow-up.
- 005-t7: the Inbox should link each gate to its diff, but a gated task is not committed (its work waits in the kept worktree `../<repo>-<spec>-t<task>` on the server), and `GET /api/diff/<sha>` (task 9) only serves commits of the integration branch. The Inbox shows the gate's files, names the worktree and links to the spec's earlier task diffs. A diff of the kept worktree (for example in `relay state` or a new read-only endpoint) would be a follow-up.
