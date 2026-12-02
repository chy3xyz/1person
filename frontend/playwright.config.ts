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
