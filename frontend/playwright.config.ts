import "./e2e/env";
import { defineConfig } from "@playwright/test";

export default defineConfig({
  testDir: "./e2e",
  // Log in once per run and share the token — see e2e/session.ts for why.
  globalSetup: "./e2e/global-setup.ts",
  // The suite runs against `next dev`, where a route is compiled on its first
  // request. The global setup warms the routes up, but a cold compile on a
  // loaded machine can still take a while — 30s was not enough.
  timeout: 60000,
  retries: 0,
  // Playwright's default is one worker per CPU core. Each worker drives its
  // own Chromium, and every one of them races `next dev` for the same
  // cores — on a machine that is already busy (a dev box usually runs a
  // browser, an IDE and the app itself) the compiles and the browsers starve
  // each other and tests hit their timeouts even though nothing is broken.
  // Two workers keep the suite under the saturation point, and it finishes
  // faster than the oversubscribed run did. CI has fewer cores and no dev
  // server to starve, but it still runs the suite one worker at a time.
  workers: process.env.CI ? 1 : 2,
  use: {
    baseURL: process.env.PLAYWRIGHT_BASE_URL ?? process.env.FRONTEND_ORIGIN ?? "http://localhost:3000",
    headless: true,
  },
  projects: [
    {
      name: "chromium",
      use: { browserName: "chromium" },
    },
  ],
  // Don't auto-start servers — they must be running already
  // This avoids complexity and port conflicts during testing
});
