import { test, expect } from "@playwright/test";
import {
  createTestApi,
  loginAsDefault,
  commentComposer,
  commentEditor,
  minimizeChatPanel,
} from "./helpers";
import type { TestApiClient } from "./fixtures";

test.describe("Comments", () => {
  let api: TestApiClient;
  let issueId: string;

  test.beforeEach(async ({ page }) => {
    api = await createTestApi();
    // Keep a handle on the issue this spec owns. The board lists every
    // issue in the workspace, and other specs delete theirs on teardown —
    // following "the first issue link" would land on a deleted one.
    const issue = await api.createIssue("E2E Comment Test " + Date.now());
    issueId = issue.id;
    await loginAsDefault(page);
  });

  test.afterEach(async () => {
    await api.cleanup();
  });

  test("can add a comment on an issue", async ({ page }) => {
    // Navigate to the issue this spec created. The href suffix matches both
    // legacy `/issues/{id}` and URL-refactored `/{slug}/issues/{id}`.
    const issueLink = page.locator(`a[href$="/issues/${issueId}"]`);
    await expect(issueLink).toBeVisible({ timeout: 5000 });
    await issueLink.click();
    await page.waitForURL(/\/issues\/[\w-]+/);

    // Wait for issue detail to load
    await expect(
      page.getByRole("button", { name: "Properties" }),
    ).toBeVisible();

    // Type a comment. The composer is a rich-text editor, not an <input>.
    const commentText = "E2E comment " + Date.now();
    const composer = commentComposer(page);
    const editor = commentEditor(page);
    await expect(editor).toBeVisible();
    await editor.fill(commentText);

    // Submit the comment — the send button is the last one in the composer.
    // The floating chat panel sits on top of it, so get it out of the way.
    await minimizeChatPanel(page);
    await composer.locator("button").last().click();

    // Comment should appear in the activity section
    await expect(page.getByText(commentText)).toBeVisible({
      timeout: 5000,
    });
  });

  test("comment submit button is disabled when empty", async ({ page }) => {
    const issueLink = page.locator(`a[href$="/issues/${issueId}"]`);
    await expect(issueLink).toBeVisible({ timeout: 5000 });
    await issueLink.click();
    await page.waitForURL(/\/issues\/[\w-]+/);

    await expect(
      page.getByRole("button", { name: "Properties" }),
    ).toBeVisible();

    // Submit button should be disabled when input is empty
    const submitBtn = commentComposer(page).locator("button").last();
    await expect(submitBtn).toBeDisabled();
  });
});
