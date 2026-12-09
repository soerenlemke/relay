// Builds the board page into dist/web, which the server serves.
// `npm run dev` serves the page with hot reload and sends /api, /login and
// /logout to a board server on port 8080; start that server with
// RELAY_BOARD_ORIGIN=http://localhost:5173, or its Origin check refuses the
// dev page's posts.
import { defineConfig } from 'vitest/config';
import react from '@vitejs/plugin-react';

export default defineConfig({
  plugins: [react()],
  build: { outDir: 'dist/web', emptyOutDir: true },
  server: {
    proxy: {
      '/api': 'http://127.0.0.1:8080',
      '/login': 'http://127.0.0.1:8080',
      '/logout': 'http://127.0.0.1:8080',
    },
  },
  test: {
    include: ['src/**/*.test.ts', 'src/**/*.test.tsx'],
  },
});
