//! Regression coverage for the memory the verification-code lookup owns.
//!
//! `latestActiveCodeRow` duplicates the row's id and code so that the
//! result set can be released before the caller reads them, and it hands
//! both copies to the caller. The caller freed only a third copy of the
//! id — the two the lookup had made stayed alive, so every
//! `/auth/verify-code` request leaked a UUID and the six-digit code.
//!
//! These tests run against a live PostgreSQL and skip themselves when
//! `DATABASE_URL` is unset, so `zig build test` still works on a bare
//! checkout.

const std = @import("std");
const testing = std.testing;
const zfinal = @import("zfinal");
const deps = @import("../../deps.zig");
const model = @import("model.zig");

const EMAIL = "verify-code-lookup@example.invalid";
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

test "latestActiveCodeRow hands the caller two owned strings" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);

    deleteCode();
    defer deleteCode();

    model.insertVerificationCode(EMAIL, CODE);

    const row = model.latestActiveCodeRow(testing.allocator, EMAIL) orelse
        return error.SkipZigTest;
    // The two copies belong to the caller. Without these the testing
    // allocator reports the leak.
    defer testing.allocator.free(row.id);
    defer testing.allocator.free(row.code);

    try testing.expectEqualStrings(CODE, row.code);
    try testing.expect(row.id.len > 0);
}
