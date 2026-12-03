//! 1p — Zig CLI client for the 1person platform.
//!
//! M1: config / login / pair / version. M2: daemon loop
//! (register/heartbeat/WS/claim). M3: task execution.
//!
//! Commands are flat: zcli's nested-subcommand parsing is broken
//! (the parent field would need to be command.Result(DaemonCmd), which
//! meta() then rejects), so `daemon pair` is exposed as `pair` and
//! the daemon loop is `daemon`.

const std = @import("std");
const zcli = @import("zcli");
const zfinal = @import("zfinal");
const build_options = @import("build_options");
const config_store = @import("config_store.zig");
const login_mod = @import("login.zig");
const pair_mod = @import("pair.zig");
const daemon_mod = @import("daemon.zig");
const query_mod = @import("query.zig");
const agent_mod = @import("agent.zig");
const update_mod = @import("update.zig");
const out = @import("out.zig");
const option_kinds = @import("option_kinds.zig");

const version = build_options.version;
const commit = build_options.commit;

// ── command tree ────────────────────────────────────────────────────
//
// Every string option below carries an explicit `.kind = .flag`. zcli v0.3.x
// classifies a `[]const u8` / `?[]const u8` field as a *positional* unless
// the option says otherwise, and the parser only matches flags — so without
// it `--workspace_id` and friends stop being accepted at all. The flag names
// themselves are the field names, unchanged.

const Root = struct {
    pub const zcli_name = "1p";
    pub const zcli_help = "1Person command-line client";

    config: ConfigCmd,
    login: LoginCmd,
    pair: PairCmd,
    daemon: DaemonCmd,
    workspaces: ListCmd,
    agents: ListCmd,
    agent: AgentCmd,
    issues: ListCmd,
    update: UpdateCmd,
    version: VersionCmd,

    pub const zcli_options = .{
        .config = .{ .help = "Show the resolved config file (path + summary)" },
        .login = .{ .help = "Log in with an email verification code and store the session token" },
        .pair = .{ .help = "Mint a workspace-bound daemon token and store it" },
        .daemon = .{ .help = "Run the local daemon worker loop (register/heartbeat/WS/claim)" },
        .workspaces = .{ .help = "List workspaces (read-only)" },
        .agents = .{ .help = "List agents in a workspace (read-only)" },
        .agent = .{ .help = "Configure an agent (set the local repository it works in)" },
        .issues = .{ .help = "List issues in a workspace (read-only)" },
        .update = .{ .help = "Self-update: download and replace the 1p binary" },
        .version = .{ .help = "Print version information" },
    };
};

const AgentCmd = struct {
    agent_id: ?[]const u8 = null,
    workspace_id: ?[]const u8 = null,
    local_path: ?[]const u8 = null,
    clear: bool = false,
    path: ?[]const u8 = null,

    pub const zcli_options = .{
        .agent_id = .{ .help = "Agent UUID to configure (required)", .kind = .flag },
        .workspace_id = .{ .help = "Workspace UUID the agent belongs to (required)", .kind = .flag },
        .local_path = .{ .help = "Absolute path of the git repository the agent works in", .kind = .flag },
        .clear = .{ .help = "Remove the agent's working directory (it answers only again)" },
        .path = .{ .help = "Config file path", .kind = .flag },
    };
};

const UpdateCmd = struct {
    from: ?[]const u8 = null,
    target: ?[]const u8 = null,

    pub const zcli_options = .{
        .from = .{ .help = "Release base URL (default: GitHub latest download)", .kind = .flag },
        .target = .{ .help = "Target binary path to replace (required — argv[0] is not resolved)", .kind = .flag },
    };
};

const ListCmd = struct {
    workspace_id: ?[]const u8 = null,
    path: ?[]const u8 = null,

    pub const zcli_options = .{
        .workspace_id = .{ .help = "Workspace UUID (required for agents/issues)", .kind = .flag },
        .path = .{ .help = "Config file path", .kind = .flag },
    };
};

const ConfigCmd = struct {
    path: ?[]const u8 = null,

    pub const zcli_options = .{
        .path = .{ .help = "Config file path (default: ~/.config/1person/config.json)", .kind = .flag },
    };
};

const LoginCmd = struct {
    server_url: ?[]const u8 = null,
    email: ?[]const u8 = null,
    code: ?[]const u8 = null,
    path: ?[]const u8 = null,

    pub const zcli_options = .{
        .server_url = .{ .help = "Server base URL (default: http://localhost:8080)", .kind = .flag },
        .email = .{ .help = "Email to log in with (prompts if omitted)", .kind = .flag },
        .code = .{ .help = "Verification code (prompts if omitted)", .kind = .flag },
        .path = .{ .help = "Config file path", .kind = .flag },
    };
};

const PairCmd = struct {
    // Optional at the type level (zcli's required-positional path blows the
    // comptime branch quota on this zig build); validated at runtime.
    workspace_id: ?[]const u8 = null,
    path: ?[]const u8 = null,

    pub const zcli_options = .{
        .workspace_id = .{ .help = "Workspace UUID to bind the daemon token to", .kind = .flag },
        .path = .{ .help = "Config file path", .kind = .flag },
    };
};

const DaemonCmd = struct {
    runtime_id: ?[]const u8 = null,
    workspace_id: ?[]const u8 = null,
    token: ?[]const u8 = null,
    path: ?[]const u8 = null,
    heartbeat_ms: ?u64 = null,
    claim_ms: ?u64 = null,

    pub const zcli_options = .{
        .runtime_id = .{ .help = "Runtime id this daemon services (required)", .kind = .flag },
        .workspace_id = .{ .help = "Workspace whose daemon token to use", .kind = .flag },
        .token = .{ .help = "Override daemon token (1d_...)", .kind = .flag },
        .path = .{ .help = "Config file path", .kind = .flag },
        .heartbeat_ms = .{ .help = "Heartbeat interval in ms (default 30000)" },
        .claim_ms = .{ .help = "Claim poll interval in ms (default 15000)" },
    };
};

const VersionCmd = struct {};

// ── dispatch ────────────────────────────────────────────────────────

pub fn main(init: std.process.Init) !void {
    // zcli's comptime meta() (FieldEnum generation via std.simd.iota) blows
    // the default 1000-branch quota on this Zig 0.17-dev build for command
    // trees with 4 subcommands. Raise it for the comptime scope of main.
    @setEvalBranchQuota(20000);

    zfinal.io_instance.init(init);
    const allocator = init.gpa;
    const io = zfinal.io_instance.io;

    var args: std.ArrayList([]const u8) = .empty;
    defer args.deinit(allocator);
    var it = init.minimal.args.iterate();
    _ = it.skip();
    while (it.next()) |arg| try args.append(allocator, arg);

    const parsed = zcli.parse(Root, args.items, allocator) catch |err| switch (err) {
        // zcli reports `--help` / `-h` by failing the parse; print the help
        // and exit successfully instead of surfacing an error name.
        //
        // This renders the *root* help. zcli v0.3.4 added
        // `print_requested_help`, which would print the help of the
        // subcommand that asked (`1p daemon --help` → the daemon help), but
        // it cannot be used yet: zcli's `print_default_val` passes an
        // optional field's unwrapped value as `*const anyopaque`, and Zig
        // 0.17.1 rejects that cast for a pointer-like child
        // (`*const []const u8` → `*const anyopaque` is not an implicit
        // coercion), so rendering the help of any command that has an
        // optional string option fails to compile. Until that is fixed
        // upstream, every `1p <command> --help` prints this list.
        error.HelpRequested => {
            out.printHelp(Root, allocator);
            std.process.exit(0);
        },
        else => {
            out.printErr("error: {s}\n", .{@errorName(err)});
            std.process.exit(1);
        },
    };
    defer zcli.free(Root, &parsed, allocator);

    switch (parsed.active) {
        .config => {
            const cmd = parsed.value.config;
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            var cfg = try config_store.load(allocator, io, path);
            defer cfg.deinit();
            out.printOut("config: {s}\n", .{path});
            out.printOut("server_url: {s}\n", .{if (cfg.server_url.len > 0) cfg.server_url else "(not set)"});
            out.printOut("token: {s}\n", .{if (cfg.token.len > 0) "(set)" else "(not set)"});
            out.printOut("daemon_tokens: {d}\n", .{cfg.daemon_tokens.count()});
        },
        .login => {
            const cmd = parsed.value.login;
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try login_mod.run(allocator, io, .{
                .server_url = cmd.server_url,
                .email = cmd.email,
                .code = cmd.code,
                .path = path,
            });
        },
        .pair => {
            const cmd = parsed.value.pair;
            const workspace_id = cmd.workspace_id orelse {
                out.printErr("error: --workspace_id is required\n", .{});
                std.process.exit(1);
            };
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try pair_mod.run(allocator, io, .{ .workspace_id = workspace_id, .path = path });
        },
        .daemon => {
            const cmd = parsed.value.daemon;
            const runtime_id = cmd.runtime_id orelse {
                out.printErr("error: --runtime_id is required\n", .{});
                std.process.exit(1);
            };
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try daemon_mod.run(allocator, io, .{
                .runtime_id = runtime_id,
                .workspace_id = cmd.workspace_id,
                .token = cmd.token,
                .path = path,
                .heartbeat_interval_ms = cmd.heartbeat_ms orelse 30000,
                .claim_interval_ms = cmd.claim_ms orelse 15000,
                // The agent CLI runs as a child of the daemon, so it
                // inherits the daemon's environment.
                .environ_map = init.environ_map,
            });
        },
        .workspaces => {
            const cmd = parsed.value.workspaces;
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try query_mod.listWorkspaces(allocator, io, .{ .path = path });
        },
        .agents => {
            const cmd = parsed.value.agents;
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try query_mod.listAgents(allocator, io, .{ .path = path, .workspace_id = cmd.workspace_id });
        },
        .agent => {
            const cmd = parsed.value.agent;
            const agent_id = cmd.agent_id orelse {
                out.printErr("error: --agent_id is required\n", .{});
                std.process.exit(1);
            };
            const ws_id = cmd.workspace_id orelse {
                out.printErr("error: --workspace_id is required\n", .{});
                std.process.exit(1);
            };
            if (cmd.clear and cmd.local_path != null) {
                out.printErr("error: --clear and --local_path cannot be used together\n", .{});
                std.process.exit(1);
            }
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try agent_mod.setLocalPath(allocator, io, .{
                .path = path,
                .workspace_id = ws_id,
                .agent_id = agent_id,
                .local_path = if (cmd.clear) null else cmd.local_path,
            });
        },
        .issues => {
            const cmd = parsed.value.issues;
            const path = try config_store.resolvePath(allocator, init.environ_map, cmd.path);
            defer allocator.free(path);
            try query_mod.listIssues(allocator, io, .{ .path = path, .workspace_id = cmd.workspace_id });
        },
        .update => {
            const cmd = parsed.value.update;
            try update_mod.run(allocator, io, .{ .from = cmd.from, .target = cmd.target });
        },
        .version => {
            out.printOut("1p {s} (commit: {s})\n", .{ version, commit });
        },
    }
}

// ── tests ───────────────────────────────────────────────────────────

test "every 1p string option is a flag" {
    // A string option without `.kind = .flag` is parsed as a positional by
    // zcli v0.3.x and stops being accepted on the command line.
    try option_kinds.expectStringOptionsAreFlags(Root);
}

test "1p daemon still accepts its string flags" {
    // zcli's comptime meta() blows the default branch quota on this tree.
    @setEvalBranchQuota(20000);
    const allocator = std.testing.allocator;
    const args = [_][]const u8{
        "daemon",
        "--runtime_id",  "r1",
        "--workspace_id", "w1",
        "--token",        "t1",
        "--path",         "/tmp/1p-config.json",
    };
    const parsed = try zcli.parse(Root, &args, allocator);
    defer zcli.free(Root, &parsed, allocator);

    try std.testing.expectEqualStrings("r1", parsed.value.daemon.runtime_id.?);
    try std.testing.expectEqualStrings("w1", parsed.value.daemon.workspace_id.?);
    try std.testing.expectEqualStrings("t1", parsed.value.daemon.token.?);
    try std.testing.expectEqualStrings("/tmp/1p-config.json", parsed.value.daemon.path.?);
}
