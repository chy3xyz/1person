import { test, expect } from "@playwright/test";
import {
  createTestApi,
  loginAsDefault,
  sidebarLink,
  minimizeChatPanel,
} from "./helpers";

test.describe("Settings", () => {
  test("updating workspace name reflects in sidebar immediately", async ({
    page,
  }) => {
    await loginAsDefault(page);
    const api = await createTestApi();

    // The current name comes from the API — the sidebar button also renders
    // the workspace avatar, so scraping it would restore the wrong value.
    const workspaces = await api.getWorkspaces();
    const workspace =
      workspaces.find((w) => w.slug === "e2e-workspace") ?? workspaces[0];
    const originalName = workspace.name;

    // The sidebar shows the workspace name in its switcher button.
    const sidebarName = page
      .locator('[data-slot="sidebar-header"] button')
      .first();

    // Navigate to settings → General
    await sidebarLink(page, "/settings").click();
    await page.waitForURL("**/settings");
    await page.getByRole("tab", { name: "General", exact: true }).click();

    // Change workspace name
    const nameInput = page.locator('input[type="text"]').first();
    await expect(nameInput).toHaveValue(originalName);
    const newName = "Renamed WS " + Date.now();
    await nameInput.fill(newName);

    // Save
    await minimizeChatPanel(page);
    await page.getByRole("button", { name: "Save", exact: true }).click();

    // Wait for the confirmation toast
    await expect(
      page.getByText("Workspace settings saved"),
    ).toBeVisible({ timeout: 5000 });

    // Sidebar should reflect the new name WITHOUT page refresh
    await expect(sidebarName).toContainText(newName);

    // Restore original name so other tests aren't affected
    await nameInput.fill(originalName);
    await page.getByRole("button", { name: "Save", exact: true }).click();
    await expect(sidebarName).toContainText(originalName);
  });
});
