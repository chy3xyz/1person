import { type BrowserContext, type Page } from "@playwright/test";
import { TestApiClient } from "./fixtures";
import { readSession, type E2ECookie } from "./session";

/**
 * Seed a browser session with auth cookies.
 *
 * The web app authenticates with the HttpOnly `1person_auth` cookie; the
 * `1person_csrf` cookie is readable by the app, which sends it back in the
 * `X-CSRF-Token` header. A localStorage token is the legacy path the product
 * is sunsetting — and it does not survive: the cookie-mode auth init on the
 * landing page fails, logs out, and wipes the stored token.
 */
export async function applyAuthCookies(
  context: BrowserContext,
  cookies: E2ECookie[],
): Promise<void> {
  if (cookies.length === 0) {
    throw new Error("No auth cookies to seed — the login did not return any");
  }
  const baseURL = process.env.PLAYWRIGHT_BASE_URL ?? "http://localhost:3000";
  await context.addCookies(
    cookies.map((cookie) => ({
      name: cookie.name,
      value: cookie.value,
      httpOnly: cookie.httpOnly,
      secure: cookie.secure,
      sameSite: cookie.sameSite,
      url: baseURL,
    })),
  );
}

/** Seed the browser with the default user's session from the global setup. */
export async function seedAuthCookies(context: BrowserContext): Promise<void> {
  await applyAuthCookies(context, readSession().cookies);
}

/**
 * Log in as the default E2E user and ensure the workspace exists first.
 *
 * The session comes from the Playwright global setup — it is shared by every
 * test so the suite does not trip the `/auth/send-code` rate limit.
 *
 * Returns the E2E workspace slug so callers can build workspace-scoped URLs.
 */
export async function loginAsDefault(page: Page): Promise<string> {
  const session = readSession();
  await seedAuthCookies(page.context());

  await page.goto(`/${session.workspaceSlug}/issues`);
  await page.waitForURL("**/issues", { timeout: 15000 });
  return session.workspaceSlug;
}

/**
 * Create a TestApiClient for the default E2E user, already authenticated.
 * Call api.cleanup() in afterEach to remove test data created during the test.
 */
export async function createTestApi(): Promise<TestApiClient> {
  const session = readSession();
  const api = new TestApiClient();
  api.setToken(session.token);
  api.setWorkspaceSlug(session.workspaceSlug);
  api.setWorkspaceId(session.workspaceId);
  return api;
}

export async function openWorkspaceMenu(page: Page) {
  // The sidebar is a shadcn `Sidebar` (a div with data-slot="sidebar"), not
  // an <aside>. The workspace switcher is the dropdown trigger in its header.
  await page.locator('[data-slot="sidebar-header"] button').first().click();
  // Wait for dropdown to appear
  await page.locator('[role="menu"]').waitFor({ state: "visible" });
}

/**
 * A sidebar navigation link.
 *
 * The sidebar renders real anchors with workspace-scoped hrefs, so match on
 * the href suffix instead of the label — labels are i18n'd and repeat
 * ("Issues" is both a sidebar link and a page heading).
 */
export function sidebarLink(page: Page, path: string) {
  return page.locator(`[data-slot="sidebar"] a[href$="${path}"]`);
}

/**
 * The comment composer on an issue detail page.
 *
 * It is the rounded card that wraps the comment editor. The card is matched
 * by its ring styling (`ring-1 ring-border`) so it stays distinguishable
 * from the chat composer, which uses a border instead.
 */
export function commentComposer(page: Page) {
  return page.locator("div.rounded-lg.bg-card.ring-1:has(.rich-text-editor)");
}

/** The comment editor inside the composer. */
export function commentEditor(page: Page) {
  return commentComposer(page).locator('[contenteditable="true"]');
}

/**
 * Minimize the floating chat panel.
 *
 * The panel is pinned to the bottom-right corner of the workspace shell and
 * overlaps whatever sits there — the comment send button and the settings
 * "Save" button both live underneath it, so their clicks land on the panel
 * instead.
 */
export async function minimizeChatPanel(page: Page) {
  const minimize = page.locator(
    "div.bg-sidebar.shadow-2xl button:has(svg.lucide-minus)",
  );
  if (await minimize.count()) {
    await minimize.first().click();
    await page.waitForTimeout(300);
  }
}
