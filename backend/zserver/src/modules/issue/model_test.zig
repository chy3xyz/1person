//! Regression coverage for the memory the issue filter queries own.
//!
//! `queryParams` takes a borrowed parameter list: it copies nothing and
//! frees nothing. The issue list and count queries duplicate one string per
//! filter value and build one clause string per filter, and neither the
//! copies nor the clauses were released — every issue list request leaked
//! one allocation per filter plus the LIMIT/OFFSET pair. The leak only
//! showed up as a SafeAllocator report in the server log, far away from
//! the line that caused it.
//!
//! The queries filter on a workspace that does not have to exist: the
//! parameters are built before the database answers, so an empty result is
//! enough to exercise the whole allocation path.
//!
//! These tests run against a live PostgreSQL and skip themselves when
//! `DATABASE_URL` is unset, so `zig build test` still works on a bare
//! checkout.

const std = @import("std");
const testing = std.testing;
const zfinal = @import("zfinal");
const deps = @import("../../deps.zig");
const model = @import("model.zig");

/// A workspace that does not exist. The filter casts it to `uuid`, so it
/// has to be a well-formed one.
const WORKSPACE_ID = "00000000-0000-0000-0000-000000000000";
/// Same, for the project and assignee filters.
const OTHER_ID = "00000000-0000-0000-0000-000000000001";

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

test "the issue list query releases its parameter payloads" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);

    // Every filter is set, so every branch of the clause builder runs.
    const items = try model.listIssuesWithFilters(
        testing.allocator,
        WORKSPACE_ID,
        "todo",
        OTHER_ID,
        OTHER_ID,
        10,
        0,
    );
    defer {
        for (items) |item| model.freeIssueResponse(testing.allocator, item);
        testing.allocator.free(items);
    }

    // The testing allocator reports the leak if the query kept the
    // parameter copies or the clause strings.
}

test "the issue count query releases its parameter payloads" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);

    _ = try model.countIssuesWithFilters(
        testing.allocator,
        WORKSPACE_ID,
        "todo",
        OTHER_ID,
        OTHER_ID,
    );

    // Same: the testing allocator reports the leak if the query kept the
    // parameter copies or the clause strings.
}
