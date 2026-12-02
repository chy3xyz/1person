/**
 * Shared E2E session state.
 *
 * The suite used to authenticate from inside every single test. The
 * `/auth/send-code` endpoint is rate limited to 5 requests per minute per
 * client IP, and a full run performs roughly twenty of them — all from
 * 127.0.0.1 — so everything after the first few tests failed with HTTP 429.
 *
 * The token is obtained once, in the Playwright global setup, and shared
 * from here. `/auth/logout` only clears cookies, it does not revoke the
 * JWT, and the token TTL is 30 days, so one login per run is enough.
 */
import { existsSync, mkdirSync, readFileSync, writeFileSync } from "fs";
import { dirname } from "path";
import { fileURLToPath } from "url";

export const E2E_USER_NAME = "E2E User";
export const E2E_USER_EMAIL = "e2e@1person.xyz";
export const E2E_WORKSPACE_NAME = "E2E Workspace";
export const E2E_WORKSPACE_SLUG = "e2e-workspace";

export interface E2ECookie {
  name: string;
  value: string;
  httpOnly: boolean;
  secure: boolean;
  sameSite: "Strict" | "Lax" | "None";
}

export interface E2ESession {
  token: string;
  workspaceSlug: string;
  workspaceId: string;
  cookies: E2ECookie[];
}

export const SESSION_FILE = fileURLToPath(new URL("./.session.json", import.meta.url));

/**
 * Parse the `Set-Cookie` headers of a `/auth/verify-code` response.
 *
 * The web app authenticates with the HttpOnly `1person_auth` cookie plus a
 * readable `1person_csrf` token, so a browser session has to be seeded with
 * those cookies — a localStorage token is the legacy path the product is
 * sunsetting, and the app wipes it when the cookie-mode auth init fails.
 */
export function parseAuthCookies(setCookieHeaders: string[]): E2ECookie[] {
  const cookies: E2ECookie[] = [];
  for (const header of setCookieHeaders) {
    const [pair, ...attrs] = header.split(";");
    const eq = pair.indexOf("=");
    if (eq < 0) continue;
    const lowerAttrs = attrs.map((a) => a.trim().toLowerCase());
    const sameSiteAttr = lowerAttrs.find((a) => a.startsWith("samesite="));
    const sameSiteValue = sameSiteAttr?.split("=")[1];
    cookies.push({
      name: pair.slice(0, eq).trim(),
      value: pair.slice(eq + 1).trim(),
      httpOnly: lowerAttrs.includes("httponly"),
      secure: lowerAttrs.includes("secure"),
      sameSite:
        sameSiteValue === "none" ? "None" : sameSiteValue === "lax" ? "Lax" : "Strict",
    });
  }
  return cookies;
}

export function writeSession(session: E2ESession): void {
  mkdirSync(dirname(SESSION_FILE), { recursive: true });
  writeFileSync(SESSION_FILE, JSON.stringify(session), "utf8");
}

export function readSession(): E2ESession {
  if (!existsSync(SESSION_FILE)) {
    throw new Error(
      `E2E session file is missing: ${SESSION_FILE}. The Playwright global setup must run before the tests.`,
    );
  }
  const parsed = JSON.parse(readFileSync(SESSION_FILE, "utf8")) as Partial<E2ESession>;
  if (!parsed.token || !parsed.workspaceSlug) {
    throw new Error(`E2E session file is incomplete: ${SESSION_FILE}`);
  }
  return {
    token: parsed.token,
    workspaceSlug: parsed.workspaceSlug,
    workspaceId: parsed.workspaceId ?? "",
    cookies: parsed.cookies ?? [],
  };
}
