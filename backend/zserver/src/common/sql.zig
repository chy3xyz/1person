//! Shared SQL query helpers.
//!
//! The parameter list is the one place where the ownership rules of
//! `zfinal`'s query API bite: `queryParams` takes a borrowed
//! `[]const SqlParam` — it copies nothing and frees nothing — so every
//! string that goes into a parameter list has to be released by whoever
//! built the list.

const std = @import("std");
const zfinal = @import("zfinal");

/// Free the string payloads a query parameter list carries.
///
/// `std.ArrayList(SqlParam).deinit` releases the list's own buffer, not
/// the payloads the entries point at. A duplicated string that went into
/// the list therefore stays alive unless this is called — and the filter
/// queries duplicate one string per filter value, so a list that is not
/// released leaks on every call.
///
/// Only the string-carrying variants own memory. An integer or a null
/// parameter has nothing to free, and reading `.text` off a union whose
/// active tag is something else is undefined behaviour — so the tag is
/// switched on rather than the field read blindly.
pub fn freeSqlParamPayloads(allocator: std.mem.Allocator, params: []const zfinal.SqlParam) void {
    for (params) |p| switch (p) {
        .text => |t| allocator.free(t),
        .blob => |b| allocator.free(b),
        else => {},
    };
}
