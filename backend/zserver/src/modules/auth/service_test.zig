//! Regression coverage for the verification-code lookup.
//!
//! The lookup hands out two copies of the code row — its id and its
//! code — and the caller has to release them. The handler released only
//! a third copy of the id, so every `/auth/verify-code` request leaked a
//! UUID and the six-digit code.
//!
//! `matchActiveCode` is where that ownership now lives: it compares the
//! code, releases the row, and hands the caller the id of the row that
//! matched. A wrong code bumps the row's attempt counter.
//!
//! These tests run against a live PostgreSQL and skip themselves when
//! `DATABASE_URL` is unset, so `zig build test` still works on a bare
//! checkout.

const std = @import("std");
const testing = std.testing;
const zfinal = @import("zfinal");
const deps = @import("../../deps.zig");
const model = @import("model.zig");
const service = @import("service.zig");

const EMAIL = "verify-code-match@example.invalid";
const CODE = "123456";

/// `std.process.Environ` can only be built from the block handed to
/// `std.process.Init`, which a test binary never receives. libc is linked,
/// so fall back to `getenv(3)`.
extern "c" fn getenv(name: [*:0]const u8) ?[*:0]const u8;

fn testDb() !?*zfinal.DB {
    if (!deps.hasPool()) {
        const url = std.mem.span(getenv("DATABASE_URL") orelse return null);
        if (url.len == 0) return null;
        _ = deps.initPool(std.heap.page_allocator, url);
        if (!deps.hasPool()) return null;
    }
    return deps.acquire() catch null;
}

fn deleteCode() void {
    const db = deps.acquire() catch return;
    defer deps.releaseBack(db);
    db.execParams(
        "DELETE FROM verification_code WHERE email = $1",
        &[_]zfinal.SqlParam{.{ .text = EMAIL }},
    ) catch {};
}

fn attempts() i64 {
    const db = deps.acquire() catch return -1;
    defer deps.releaseBack(db);
    var rs = db.queryParams(
        "SELECT attempts FROM verification_code WHERE email = $1",
        &[_]zfinal.SqlParam{.{ .text = EMAIL }},
    ) catch return -1;
    defer rs.deinit();
    if (rs.rows.items.len == 0) return -1;
    const text = rs.rows.items[0].getText(0) orelse return -1;
    return std.fmt.parseInt(i64, text, 10) catch -1;
}

test "matchActiveCode releases the row it looked up" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);

    deleteCode();
    defer deleteCode();

    model.insertVerificationCode(EMAIL, CODE);

    const id = try service.matchActiveCode(testing.allocator, EMAIL, CODE, false);
    defer if (id) |i| testing.allocator.free(i);

    try testing.expect(id != null);
    // The testing allocator reports the leak if the lookup kept the two
    // copies it made of the row's id and code.
}

test "matchActiveCode rejects a wrong code and counts the attempt" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);

    deleteCode();
    defer deleteCode();

    model.insertVerificationCode(EMAIL, CODE);

    const id = try service.matchActiveCode(testing.allocator, EMAIL, "999999", false);
    defer if (id) |i| testing.allocator.free(i);

    try testing.expect(id == null);
    try testing.expectEqual(@as(i64, 1), attempts());
}

test "matchActiveCode finds nothing for an email without a code" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);

    deleteCode();

    const id = try service.matchActiveCode(testing.allocator, EMAIL, CODE, false);
    defer if (id) |i| testing.allocator.free(i);

    try testing.expect(id == null);
}
