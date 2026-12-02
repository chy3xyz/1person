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

    await expect(
      page.getByRole("heading", { name: "Settings", exact: true }),
    ).toBeVisible();
    await expect(
      page.getByRole("tab", { name: "General", exact: true }),
    ).toBeVisible();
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
