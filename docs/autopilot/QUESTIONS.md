# Autopilot questions

Open points from the unattended build of specs 004 and 005 on branch `board`.

- 004-t6: a run killed from outside (reboot, out of memory, `systemctl stop`) leaves its lock and its queue job `running`; each container has its own host name, so relay treats both as active for `autopilot.staleLockHours` (24 h). Documented in `server/README.md` with the manual way out; a `relay queue reset <id>` command (or a lock check that knows the container setup) would be a follow-up.
