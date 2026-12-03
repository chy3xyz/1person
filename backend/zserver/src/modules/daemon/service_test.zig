//! Regression coverage for the `daemon:status_changed` event frame.
//!
//! The frontend subscribes to realtime events by their exact `type`
//! string (`packages/core/api/ws-client.ts` looks the type up in a map,
//! no prefix matching). The clients listened for `daemon:register` while
//! the server only ever published `daemon:status_changed`, so the
//! subscription never fired: the "add a computer" dialog sat on
//! "waiting for your computer" forever, and the runtime picker had to
//! fall back to its 2s poll.
//!
//! The frame also carries the `runtime_id` of the machine that changed.
//! A client that is waiting for one specific computer needs it to link
//! straight to that runtime; the sweeper sweeps several runtimes at
//! once and cannot name one, so the field is absent there.
//!
//! These tests need no database — they assert the wire format directly.

const std = @import("std");
const service = @import("service.zig");

test "the runtime status event carries the type the clients subscribe to" {
    const allocator = std.testing.allocator;
    const text = try service.runtimeStatusChangedPayload(allocator, "ws-1", null);
    defer allocator.free(text);

    try std.testing.expect(std.mem.indexOf(u8, text, "\"type\":\"daemon:status_changed\"") != null);
    // The name the clients used to listen for. If this string ever
    // reappears in a payload, the two sides have drifted again.
    try std.testing.expect(std.mem.indexOf(u8, text, "daemon:register") == null);
}

test "the runtime status event names the runtime that changed" {
    const allocator = std.testing.allocator;
    const text = try service.runtimeStatusChangedPayload(allocator, "ws-1", "rt-42");
    defer allocator.free(text);

    try std.testing.expect(std.mem.indexOf(u8, text, "\"runtime_id\":\"rt-42\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "\"workspace_id\":\"ws-1\"") != null);
}

test "the runtime status event omits the runtime id when the caller cannot name one" {
    const allocator = std.testing.allocator;
    const text = try service.runtimeStatusChangedPayload(allocator, "ws-1", null);
    defer allocator.free(text);

    try std.testing.expect(std.mem.indexOf(u8, text, "runtime_id") == null);
    try std.testing.expect(std.mem.indexOf(u8, text, "\"workspace_id\":\"ws-1\"") != null);
}

test "the runtime status event is well-formed JSON" {
    const allocator = std.testing.allocator;
    const text = try service.runtimeStatusChangedPayload(allocator, "ws-1", "rt-42");
    defer allocator.free(text);

    // A malformed frame is dropped by the client's trust boundary
    // (`ws-client.ts` requires a string `type` and an object payload),
    // so the event would be lost without a word.
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
    defer parsed.deinit();

    const root = parsed.value.object;
    try std.testing.expectEqualStrings("daemon:status_changed", root.get("type").?.string);
    const payload = root.get("payload").?.object;
    try std.testing.expectEqualStrings("ws-1", payload.get("workspace_id").?.string);
    try std.testing.expectEqualStrings("rt-42", payload.get("runtime_id").?.string);
}
