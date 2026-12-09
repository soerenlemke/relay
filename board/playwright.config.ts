// End-to-end tests of the board page at phone (390 px) and desktop (1366 px)
// width, against the real server with the stub relay (src/server/testdata).
// PW_CHROMIUM_PATH points to an installed Chromium when Playwright's own
// browser is not downloaded (e.g. /opt/pw-browsers/.../chrome).
import { defineConfig } from '@playwright/test';
import { E2E_PORT, serverEnv } from './e2e/setup.ts';

export default defineConfig({
  testDir: 'e2e',
  // The tests share one server and one stub state file.
  workers: 1,
  fullyParallel: false,
  retries: process.env.CI ? 1 : 0,
  reporter: process.env.CI ? 'list' : 'line',
  use: {
    baseURL: `http://127.0.0.1:${E2E_PORT}`,
    launchOptions: process.env.PW_CHROMIUM_PATH ? { executablePath: process.env.PW_CHROMIUM_PATH } : {},
  },
  projects: [
    { name: 'phone', use: { viewport: { width: 390, height: 844 } } },
    { name: 'desktop', use: { viewport: { width: 1366, height: 768 } } },
  ],
  webServer: {
    command: 'node src/server/main.ts',
    url: `http://127.0.0.1:${E2E_PORT}/health`,
    reuseExistingServer: false,
    env: serverEnv(),
    stdout: 'pipe',
  },
});
