# relay board image (spec 005): the built page and the server on Node 24
# slim, with PowerShell (relay itself), git and the GitHub CLI (git
# credentials for `relay state`'s fetch from GH_TOKEN, CI runs). Runs as a
# user without root (uid 10001, the same as the relay runner image).
#
#   docker build -t relay-board board
#
# Used by server/compose.yaml (service "board"); the repository folder is
# shared with the runner at /work (repository at /work/repo).

FROM node:24-bookworm-slim AS build
WORKDIR /board
COPY package.json package-lock.json ./
RUN npm ci
COPY . .
RUN npm run build

FROM node:24-bookworm-slim
ARG PWSH_VERSION=7.5.4
ARG GH_VERSION=2.63.2
ARG TARGETARCH=amd64

RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl git libicu72 \
 && rm -rf /var/lib/apt/lists/*

RUN set -eux; \
    arch="x64"; [ "$TARGETARCH" = "arm64" ] && arch="arm64"; \
    curl -fsSL -o /tmp/pwsh.tgz "https://github.com/PowerShell/PowerShell/releases/download/v${PWSH_VERSION}/powershell-${PWSH_VERSION}-linux-${arch}.tar.gz"; \
    mkdir -p /opt/microsoft/powershell; \
    tar -xzf /tmp/pwsh.tgz -C /opt/microsoft/powershell; \
    chmod +x /opt/microsoft/powershell/pwsh; \
    ln -s /opt/microsoft/powershell/pwsh /usr/local/bin/pwsh; \
    rm /tmp/pwsh.tgz; \
    curl -fsSL -o /tmp/gh.tgz "https://github.com/cli/cli/releases/download/v${GH_VERSION}/gh_${GH_VERSION}_linux_${TARGETARCH}.tar.gz"; \
    tar -xzf /tmp/gh.tgz -C /tmp; \
    install -m 0755 "/tmp/gh_${GH_VERSION}_linux_${TARGETARCH}/bin/gh" /usr/local/bin/gh; \
    rm -rf /tmp/gh.tgz "/tmp/gh_${GH_VERSION}_linux_${TARGETARCH}"

WORKDIR /app
COPY package.json package-lock.json ./
RUN npm ci --omit=dev && npm cache clean --force
COPY --from=build /board/dist ./dist
COPY src/server ./src/server

RUN groupadd --gid 10001 relay \
 && useradd --uid 10001 --gid relay --create-home --shell /usr/sbin/nologin relay
USER relay
RUN git config --global credential.https://github.com.helper '!gh auth git-credential'

# Inside the container the board listens on all addresses; which host
# address reaches it is decided by the port mapping (compose.yaml).
ENV RELAY_BOARD_BIND=0.0.0.0 \
    RELAY_BOARD_PORT=8080 \
    RELAY_REPO=/work/repo \
    NODE_ENV=production
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=5s --start-period=20s \
  CMD ["node", "-e", "fetch('http://127.0.0.1:8080/health').then(r => process.exit(r.ok ? 0 : 1), () => process.exit(1))"]
CMD ["node", "src/server/main.ts"]
