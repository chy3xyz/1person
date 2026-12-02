import { test, expect } from "@playwright/test";
import { TestApiClient } from "./fixtures";
import { applyAuthCookies } from "./helpers";

// Smoke test for Onboarding V2: verifies the new per-question flow
// renders and captures screenshots for review. Uses a unique email
// per run so the user is always a fresh, un-onboarded user landing
// on /onboarding.

const EMAIL = `onboarding-v2-${Date.now()}@localhost`;
const SHOTS_DIR = "/tmp/onboarding-v2-shots";
const BASE_URL = process.env.PLAYWRIGHT_BASE_URL ?? "http://localhost:3000";

test.use({ viewport: { width: 1440, height: 900 } });

/**
 * Sign a brand-new account in and seed the browser with its session.
 *
 * The web app authenticates with the HttpOnly `1person_auth` cookie, so the
 * fresh account's cookies have to land in the browser context — a
 * localStorage token is the legacy path the product is sunsetting.
 */
async function signInNewUser(page: import("@playwright/test").Page, email: string, name: string) {
  const api = new TestApiClient();
  await api.login(email, name);
  await applyAuthCookies(page.context(), api.getCookies());
  return api;
}

test("onboarding v2 — welcome → source → role → use_case (skip path)", async ({ page }) => {
  await signInNewUser(page, EMAIL, "OBv2 Tester");

  await page.goto("/onboarding");
  await page.waitForLoadState("networkidle");

  // 1. Welcome screen
  await expect(page.getByRole("button", { name: "Continue on web" })).toBeVisible({ timeout: 15000 });
  await page.screenshot({ path: `${SHOTS_DIR}/01-welcome.png`, fullPage: false });

  // Click Start exploring to advance to Source
  await page.getByRole("button", { name: "Continue on web" }).click();

  // 2. Source step
  await expect(page.getByText("How did you hear about 1Person?")).toBeVisible({ timeout: 10000 });
  await expect(page.getByText(`Step 1 of 5`)).toBeVisible();
  await page.waitForTimeout(500);
  await page.screenshot({ path: `${SHOTS_DIR}/02-source.png` });

  // Pick Friends/colleagues then click Continue to advance.
  await page.getByRole("radio", { name: /Friends or colleagues/i }).click();
  await page.getByRole("button", { name: "Continue" }).click();

  // 3. Role step
  await expect(page.getByText("Which best describes you?")).toBeVisible({ timeout: 10000 });
  await expect(page.getByText(`Step 2 of 5`)).toBeVisible();
  await page.waitForTimeout(500);
  await page.screenshot({ path: `${SHOTS_DIR}/03-role.png` });

  // Skip role
  await page.getByRole("button", { name: "Skip" }).click();

  // 4. Use case step
  await expect(page.getByText("What do you want to use 1Person for?")).toBeVisible({ timeout: 10000 });
  await expect(page.getByText(`Step 3 of 5`)).toBeVisible();
  await page.waitForTimeout(500);
  await page.screenshot({ path: `${SHOTS_DIR}/04-use-case.png` });

  // Pick ship_code then Continue → workspace step. The use-case step is
  // multi-select, so its options are checkboxes (source and role are
  // single-select radios).
  await page.getByRole("checkbox", { name: /Ship code with AI agents/i }).click();
  await page.getByRole("button", { name: "Continue" }).click();

  // 5. Workspace step (legacy)
  await expect(page.getByRole("heading", { name: /Name your workspace/i })).toBeVisible({ timeout: 10000 });
  await page.screenshot({ path: `${SHOTS_DIR}/05-workspace.png` });
});

test("onboarding v2 — rage-skip all 3 questions", async ({ page }) => {
  await signInNewUser(page, `rage-skip-${Date.now()}@localhost`, "Rage Skipper");

  await page.goto("/onboarding");
  await page.waitForLoadState("networkidle");

  await page.getByRole("button", { name: "Continue on web" }).click();
  await expect(page.getByText("How did you hear about 1Person?")).toBeVisible({ timeout: 10000 });

  // Skip × 3
  await page.getByRole("button", { name: "Skip" }).click();
  await expect(page.getByText("Which best describes you?")).toBeVisible({ timeout: 10000 });
  await page.getByRole("button", { name: "Skip" }).click();
  await expect(page.getByText("What do you want to use 1Person for?")).toBeVisible({ timeout: 10000 });
  await page.getByRole("button", { name: "Skip" }).click();

  // Lands on workspace step
  await expect(page.getByRole("heading", { name: /Name your workspace/i })).toBeVisible({ timeout: 10000 });
  await page.screenshot({ path: `${SHOTS_DIR}/06-after-rage-skip.png` });
});

test("onboarding v2 — zh-Hans renders Chinese labels", async ({ page, context }) => {
  await context.addCookies([
    { name: "1person-locale", value: "zh-Hans", url: BASE_URL },
  ]);
  await signInNewUser(page, `zh-${Date.now()}@localhost`, "中文用户");

  await page.goto("/onboarding");
  await page.waitForLoadState("networkidle");

  await page.getByRole("button").first().click().catch(() => {});

  // Source screen — Chinese question
  await expect(page.getByText("你是从哪里了解到 1Person 的？")).toBeVisible({ timeout: 10000 });
  await page.waitForTimeout(500);
  await page.screenshot({ path: `${SHOTS_DIR}/07-source-zh.png` });
});
