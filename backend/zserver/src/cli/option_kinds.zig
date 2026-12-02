//! Guard for zcli's option kinds.
//!
//! zcli v0.3.x classifies a string field as a *positional* unless the option
//! declares `.kind = .flag`, and the parser only matches flags. A string
//! option that silently becomes a positional stops being accepted on the
//! command line — `--workspace_id` turns into `error: UnknownFlag` — so
//! every string option has to say `.kind = .flag` explicitly.
//!
//! The flag names themselves are the struct field names, unchanged: the
//! upgrade changed how a field is *classified*, not how it is spelled.

const std = @import("std");
const zcli = @import("zcli");

/// The field types zcli turns into positionals unless the option says
/// otherwise. Mirrors `zcli.command.field_kind`.
fn isStringLike(comptime T: type) bool {
    if (T == []const u8 or T == []const []const u8) return true;
    return switch (@typeInfo(T)) {
        .optional => |o| o.child == []const u8,
        else => false,
    };
}

/// Fails with `error.StringOptionIsNotAFlag` when `Cmd` has a string option
/// that zcli would parse as a positional instead of a flag. Subcommands are
/// checked too.
pub fn expectStringOptionsAreFlags(comptime Cmd: type) !void {
    // zcli's comptime meta() builds a FieldEnum per command tree, which
    // blows the default 1000-branch quota on a wide tree.
    @setEvalBranchQuota(20000);
    const info = @typeInfo(Cmd).@"struct";
    inline for (info.field_names, info.field_types) |name, field_type| {
        if (comptime zcli.command.is_struct(field_type)) {
            try expectStringOptionsAreFlags(field_type);
            continue;
        }
        if (comptime !isStringLike(field_type)) continue;
        const kind = comptime zcli.command.field_kind(Cmd, name, field_type);
        if (comptime kind == .flag) continue;
        std.debug.print(
            "option --{s} is a {s}, not a flag: zcli would reject it on the command line\n",
            .{ name, @tagName(kind) },
        );
        return error.StringOptionIsNotAFlag;
    }
}
