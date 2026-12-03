//! Regression coverage for the ownership rules of a query parameter list.
//!
//! `queryParams` takes a borrowed `[]const SqlParam`: it copies nothing and
//! frees nothing. `std.ArrayList(SqlParam).deinit` releases the list's own
//! buffer, not the payloads its entries point at, so a duplicated string
//! that went into the list stays alive unless the caller releases it.
//!
//! The filter queries duplicate one string per filter value, so a list that
//! is not released leaks on every call — the issue list endpoint leaked
//! one allocation per filter plus the LIMIT/OFFSET pair, on every request.

const std = @import("std");
const testing = std.testing;
const zfinal = @import("zfinal");
const sql = @import("sql.zig");

test "freeSqlParamPayloads releases the text payloads" {
    var params: std.ArrayList(zfinal.SqlParam) = .empty;
    defer params.deinit(testing.allocator);

    try params.append(testing.allocator, .{ .text = try testing.allocator.dupe(u8, "hello") });
    try params.append(testing.allocator, .{ .text = try testing.allocator.dupe(u8, "world") });

    sql.freeSqlParamPayloads(testing.allocator, params.items);

    // The payload slices are gone; only the list entries remain. The
    // testing allocator reports the leak if the helper did not release
    // them, so there is nothing to assert about the memory itself.
    try testing.expectEqual(@as(usize, 2), params.items.len);
}

test "freeSqlParamPayloads leaves the parameters that own nothing alone" {
    var params: std.ArrayList(zfinal.SqlParam) = .empty;
    defer params.deinit(testing.allocator);

    try params.append(testing.allocator, .{ .int = 42 });
    try params.append(testing.allocator, .{ .real = 1.5 });
    try params.append(testing.allocator, zfinal.SqlParam{ .null = {} });

    sql.freeSqlParamPayloads(testing.allocator, params.items);

    // Reading `.text` off a union whose active tag is something else is
    // undefined behaviour — the helper has to switch on the tag, not read
    // the field blindly. A blind read trips the safety check here.
    try testing.expectEqual(@as(i64, 42), params.items[0].int);
    try testing.expectEqual(@as(f64, 1.5), params.items[1].real);
    try testing.expect(params.items[2] == .null);
}

test "freeSqlParamPayloads accepts an empty list" {
    sql.freeSqlParamPayloads(testing.allocator, &[_]zfinal.SqlParam{});
}
