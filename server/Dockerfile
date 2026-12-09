# relay runner: PowerShell, git, the GitHub CLI and the agent CLIs that
# relay.config.json names, for `relay queue run` on a server (spec 004).
#
# Build (from the relay repository root):
#   docker build -f server/Dockerfile -t relay-runner \
#     --build-arg AGENT_CLIS="claude" server
#
# The repository is a volume: mount the folder that CONTAINS the repository at
# /work, because relay puts worktrees next to the repository
# (/work/<repo>-<branch>, /work/<repo>-<spec>-t<task>). Secrets come from an
# env file outside the repository (docker run --env-file), never from here.
# See server/README.md.

FROM node:24-bookworm-slim

# Versions are pinned on purpose; raise them deliberately.
ARG PWSH_VERSION=7.5.4
ARG GH_VERSION=2.63.2
# Space-separated: claude, copilot. Only these are installed.
ARG AGENT_CLIS="claude"
ARG CLAUDE_CODE_VERSION=2.1.330
ARG COPILOT_VERSION=1.0.114
ARG TARGETARCH=amd64

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git libicu72 less \
 && rm -rf /var/lib/apt/lists/*

# PowerShell from the release tarball (no extra apt repository needed).
RUN set -eux; \
    arch="x64"; [ "$TARGETARCH" = "arm64" ] && arch="arm64"; \
    curl -fsSL -o /tmp/pwsh.tgz "https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-${arch}.tar.gz"; \
    mkdir -p /opt/microsoft/powershell; \
    tar -xzf /tmp/pwsh.tgz -C /opt/microsoft/powershell; \
    chmod +x /opt/microsoft/powershell/pwsh; \
    ln -s /opt/microsoft/powershell/pwsh /usr/local/bin/pwsh; \
    rm /tmp/pwsh.tgz

# GitHub CLI from its release tarball.
RUN set -eux; \
    curl -fsSL -o /tmp/gh.tgz "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    tar -xzf /tmp/gh.tgz -C /tmp; \
    install -m 0755 "/tmp/gh_${GH_VERSION}_linux_${TARGETARCH}/bin/gh" /usr/local/bin/gh; \
    rm -rf /tmp/gh.tgz "/tmp/gh_${GH_VERSION}_linux_${TARGETARCH}"

# Agent CLIs named by the build argument.
RUN set -eux; \
    for cli in $AGENT_CLIS; do \
      case "$cli" in \
        claude)  npm install -g "@anthropic-ai/claude-code@${CLAUDE_CODE_VERSION}" ;; \
        copilot) npm install -g "@github/copilot@${COPILOT_VERSION}" ;; \
        *) echo "unknown agent CLI: $cli" >&2; exit 1 ;; \
      esac; \
    done; \
    npm cache clean --force

# A user without root. Give the mounted folder to this uid on the host:
#   sudo chown -R 10001:10001 /srv/relay
RUN groupadd --gid 10001 relay \
 && useradd --uid 10001 --gid relay --create-home --shell /usr/sbin/nologin relay

USER relay
# git pushes with the token from GH_TOKEN (env file) through the GitHub CLI.
RUN git config --global credential.https://github.com.helper '!gh auth git-credential' \
 && git config --global init.defaultBranch main

WORKDIR /work/repo

# relay.ps1 is the copy installed in the repository (install.ps1), so the
# repository decides which relay version runs.
ENTRYPOINT ["pwsh", "-NoProfile", "-File", "/work/repo/scripts/relay.ps1"]
CMD ["queue", "run"]
