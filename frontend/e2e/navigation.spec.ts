import { test, expect } from "@playwright/test";
import { loginAsDefault, sidebarLink } from "./helpers";

test.describe("Navigation", () => {
  test.beforeEach(async ({ page }) => {
    await loginAsDefault(page);
  });

  test("sidebar navigation works", async ({ page }) => {
    // Click Inbox
    await sidebarLink(page, "/inbox").click();
    await page.waitForURL("**/inbox");
    await expect(page).toHaveURL(/\/inbox/);

    // Click Agents
    await sidebarLink(page, "/agents").click();
    await page.waitForURL("**/agents");
    await expect(page).toHaveURL(/\/agents/);

    // Click Issues
    await sidebarLink(page, "/issues").click();
    await page.waitForURL("**/issues");
    await expect(page).toHaveURL(/\/issues/);
  });

  test("settings page loads from the sidebar", async ({ page }) => {
    // Settings lives in the sidebar's "Configure" group. The workspace
    // switcher dropdown only offers the workspace list and "Log out".
    await sidebarLink(page, "/settings").click();
    await page.waitForURL("**/settings");

    // The suite runs against `next dev`, which compiles a route the first
    // time it is requested. The global setup warms the settings route's
    // server render, but the browser still pulls the page's client chunk
    // for the first time here, and on a loaded machine that compile can
    // outlast Playwright's 5s expect default — the page was still empty
    // when the assertion ran, and the test failed with "element(s) not
    // found". The test timeout is 60s; this is the expect timeout, which
    // is a separate setting and defaults to 5s.
    await expect(
      page.getByRole("heading", { name: "Settings", exact: true }),
    ).toBeVisible({ timeout: 15000 });
    await expect(
      page.getByRole("tab", { name: "General", exact: true }),
    ).toBeVisible({ timeout: 15000 });
  });

  test("agents page shows agent list", async ({ page }) => {
    await sidebarLink(page, "/agents").click();
    await page.waitForURL("**/agents");

    // Should show "Agents" heading
    await expect(
      page.getByRole("heading", { name: "Agents", exact: true }),
    ).toBeVisible();
  });
});
