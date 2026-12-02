/**
 * Playwright global setup — authenticate the default E2E user once per run.
 *
 * Doing this per test burned through the `/auth/send-code` rate limit (5
 * requests per minute per client IP) and left most of the suite failing
 * with HTTP 429. See `session.ts` for the details.
 */
import "./env";
import { TestApiClient } from "./fixtures";
import {
  E2E_USER_EMAIL,
  E2E_USER_NAME,
  E2E_WORKSPACE_NAME,
  E2E_WORKSPACE_SLUG,
  writeSession,
} from "./session";

const FRONTEND_URL = process.env.PLAYWRIGHT_BASE_URL ?? "http://localhost:3000";

/**
 * Warm the dev server's route cache.
 *
 * `next dev` compiles a route the first time it is requested, and a compile
 * that lands in the middle of a test makes the dev server reload the page —
 * which cancels the client-side navigation the test is waiting for. That
 * shows up as a `waitForURL` timeout, not as a compile error.
 *
 * Requesting every route the specs touch once up front moves the cost here.
 * The response body is consumed so the compile is definitely finished before
 * the first test starts.
 */
async function warmRoutes(paths: string[]): Promise<void> {
  await Promise.all(
    paths.map(async (path) => {
      try {
        const res = await fetch(`${FRONTEND_URL}${path}`, {
          redirect: "manual",
        });
        await res.text();
      } catch {
        // The frontend may not be up yet — the tests will report that.
      }
    }),
  );
}

export default async function globalSetup(): Promise<void> {
  const api = new TestApiClient();
  await api.login(E2E_USER_EMAIL, E2E_USER_NAME);
  // The dashboard guard sends un-onboarded accounts to /onboarding.
  await api.markOnboarded(E2E_USER_EMAIL);
  const workspace = await api.ensureWorkspace(E2E_WORKSPACE_NAME, E2E_WORKSPACE_SLUG);

  const token = api.getToken();
  if (!token) {
    throw new Error("E2E global setup: login did not return a token");
  }

  writeSession({
    token,
    workspaceSlug: workspace.slug,
    workspaceId: workspace.id,
    cookies: api.getCookies(),
  });

  // A throwaway issue so the issue-detail route can be warmed as well.
  const warmupIssue = await api.createIssue(
    `E2E Warmup ${Date.now()}`,
  );
  try {
    await warmRoutes([
      "/login",
      "/onboarding",
      `/${workspace.slug}/issues`,
      `/${workspace.slug}/issues/${warmupIssue.id}`,
      `/${workspace.slug}/inbox`,
      `/${workspace.slug}/agents`,
      `/${workspace.slug}/settings`,
    ]);
  } finally {
    await api.cleanup();
  }
}
