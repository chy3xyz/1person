//! zserver — Zig rewrite of the 1Person Go server.

const std = @import("std");
const zcli = @import("zcli");
const zfinal = @import("zfinal");
const server = @import("server.zig");
const migrate_mod = @import("migrate.zig");
const out = @import("cli/out.zig");
const option_kinds = @import("cli/option_kinds.zig");
const build_options = @import("build_options");

const version = build_options.version;
const commit = build_options.commit;

const ServerCmd = struct {
    //! Start the HTTP server.

    pub const zcli_help = "Start the HTTP server";

    port: ?u16 = null,
    db_url: ?[]const u8 = null,

    // `.kind = .flag` is required: zcli v0.3.x treats a string field as a
    // positional unless the option says otherwise, and the parser only
    // matches flags.
    pub const zcli_options = .{
        .port = .{ .help = "HTTP listen port (env: PORT, default: 8080)" },
        .db_url = .{ .help = "Database URL (env: DATABASE_URL)", .kind = .flag },
    };
};

const MigrateCmd = struct {
    //! Apply SQL migrations from backend/zserver/migrations/.

    pub const zcli_help = "Apply pending database migrations";

    db_url: ?[]const u8 = null,

    pub const zcli_options = .{
        .db_url = .{ .help = "Database URL (env: DATABASE_URL or ONEPERSON_DATABASE_URL)", .kind = .flag },
    };
};

const VersionCmd = struct {
    //! Show version information.

    pub const zcli_help = "Show version information";
};

const Root = struct {
    //! 1Person server CLI — Zig rewrite.

    pub const zcli_name = "zserver";
    pub const zcli_help = "1Person server CLI";

    server: ServerCmd,
    migrate: MigrateCmd,
    version: VersionCmd,
};

fn handle_server(cmd: ServerCmd, init: std.process.Init) !void {
    try server.run(init.gpa, init.environ_map, .{
        .port = cmd.port,
        .db_url = cmd.db_url,
    });
}

fn handle_migrate(cmd: MigrateCmd, init: std.process.Init) !void {
    const allocator = std.heap.page_allocator;
    // --db-url flag wins; otherwise fall back to the DATABASE_URL /
    // ONEPERSON_DATABASE_URL env vars (documented in the zcli_options).
    // Reading the env here keeps `zserver migrate` usable in containers
    // and CI without an explicit flag.
    const db_url = cmd.db_url orelse
        init.environ_map.get("DATABASE_URL") orelse
        init.environ_map.get("ONEPERSON_DATABASE_URL");
    try migrate_mod.run(allocator, db_url);
}

fn handle_version(_: VersionCmd) !void {
    std.debug.print("zserver {s} (commit: {s})\n", .{ version, commit });
}

pub fn main(init: std.process.Init) !void {
    zfinal.io_instance.init(init);

    const allocator = init.gpa;

    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(allocator);

    var it = init.minimal.args.iterate();
    _ = it.skip();
    while (it.next()) |arg| {
        try args.append(allocator, arg);
    }

    const parsed = zcli.parse(Root, args.items, allocator) catch |err| switch (err) {
        // zcli reports `--help` / `-h` by failing the parse; print the help
        // and exit successfully instead of surfacing an error name.
        //
        // This renders the *root* help; zcli v0.3.4's
        // `print_requested_help` (which would render the help of the
        // subcommand that asked) cannot be used yet — see the same note in
        // `src/cli/main.zig`.
        error.HelpRequested => {
            out.printHelp(Root, allocator);
            std.process.exit(0);
        },
        else => {
            std.debug.print("error: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        },
    };
    defer zcli.free(Root, &parsed, allocator);

    switch (parsed.active) {
        .server => try handle_server(parsed.value.server, init),
        .migrate => try handle_migrate(parsed.value.migrate, init),
        .version => try handle_version(parsed.value.version),
    }
}

// ── tests ───────────────────────────────────────────────────────────

test "every zserver string option is a flag" {
    // A string option without `.kind = .flag` is parsed as a positional by
    // zcli v0.3.x and stops being accepted on the command line — the
    // `--db_url` the migration script passes is one of them.
    try option_kinds.expectStringOptionsAreFlags(ServerCmd);
    try option_kinds.expectStringOptionsAreFlags(MigrateCmd);
}

test "zserver migrate still accepts --db_url" {
    const allocator = std.testing.allocator;
    const args = [_][]const u8{ "--db_url", "postgres://example" };
    const parsed = try zcli.parse(MigrateCmd, &args, allocator);
    defer zcli.free(MigrateCmd, &parsed, allocator);

    try std.testing.expectEqualStrings("postgres://example", parsed.db_url.?);
}
