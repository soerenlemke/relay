// Starts the board: reads the configuration, refuses to start without a
// login mode, and listens on RELAY_BOARD_BIND:RELAY_BOARD_PORT.
// Run with Node 24: node src/server/main.ts

import { fileURLToPath } from 'node:url';
import { serve } from '@hono/node-server';
import { ConfigError, loadConfig } from './config.ts';
import type { BoardConfig } from './config.ts';
import { createApp } from './app.ts';
import { RelayRunner } from './relay.ts';
import { StateService } from './state.ts';

function start(): void {
  let config: BoardConfig;
  try {
    config = loadConfig(process.env);
  } catch (error) {
    if (error instanceof ConfigError) {
      console.error(`relay board: ${error.message}`);
      process.exit(1);
    }
    throw error;
  }
  for (const warning of config.warnings) console.warn(`relay board: warning: ${warning}`);

  const runner = new RelayRunner({ command: config.relayCmd, cwd: config.repo });
  const state = new StateService({ runner, repo: config.repo, refreshSeconds: config.refreshSeconds });
  state.start();
  const staticRoot = fileURLToPath(new URL('../../dist/web', import.meta.url));
  const app = createApp({ config, state, actions: { runner, state, repo: config.repo }, staticRoot });
  serve({ fetch: app.fetch, hostname: config.bind, port: config.port }, (info) => {
    console.log(`relay board on http://${config.bind}:${info.port} (login: ${config.auth}, repository: ${config.repo})`);
  });
}

start();
