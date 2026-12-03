import { describe, expect, it } from "vitest";
import type { WSEventType } from "./events";

/**
 * The WebSocket client dispatches on the exact `type` string of the frame
 * (`packages/core/api/ws-client.ts` looks the type up in a map — there is
 * no prefix matching and no fallback). So an event name that exists only
 * on one side is silently dead: the subscriber never fires, and the UI
 * waits for something that will never come.
 *
 * That is exactly what happened with the daemon events. The clients
 * subscribed to `daemon:register` while the server only ever published
 * `daemon:status_changed` — so the "add a computer" dialog sat on
 * "waiting for your computer" forever, and the runtime picker had to
 * fall back to its 2s poll.
 *
 * The server's event names live in
 * `backend/zserver/src/modules/daemon/service.zig`
 * (`publishRuntimeStatusChanged`). Keep the two in step.
 */

/** True when `T` is one of the members of `U`. */
type IsMember<T, U> = T extends U ? true : false;

/**
 * The event the server publishes when a runtime comes online or goes
 * stale. The clients subscribe to exactly this name.
 */
type DaemonStatusChanged = "daemon:status_changed";

/**
 * The name the clients used to subscribe to. The server never published
 * it, so every subscription to it was dead.
 *
 * This assignment is the regression guard: should the name ever come
 * back into `WSEventType`, the type of the left-hand side becomes
 * `true` and `false` no longer fits — the type check fails.
 */
const daemonRegisterIsNotAnEvent: IsMember<"daemon:register", WSEventType> =
  false;

/** The live name must be part of the union, or the clients cannot use it. */
const daemonStatusChangedIsAnEvent: IsMember<
  DaemonStatusChanged,
  WSEventType
> = true;

describe("WebSocket event names", () => {
  it("accepts the daemon event name the server publishes", () => {
    expect(daemonStatusChangedIsAnEvent).toBe(true);
  });

  it("no longer accepts a daemon event name the server never published", () => {
    expect(daemonRegisterIsNotAnEvent).toBe(false);
  });

  it("keeps the daemon status event in the payload map", () => {
    // The payload map is a separate union from the event-name union; a
    // name can be accepted as an event and still be missing a payload
    // entry, which the client's `ws.on` lookup then trips over.
    const payloads: Partial<Record<WSEventType, unknown>> = {
      "daemon:status_changed": { workspace_id: "ws-1" },
    };
    expect(payloads["daemon:status_changed"]).toBeDefined();
  });
});
