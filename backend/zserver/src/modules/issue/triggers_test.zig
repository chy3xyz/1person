//! Regression coverage for the comment trigger path.
//!
//! A comment can put agents to work: the issue's agent assignee is
//! notified, and every agent (or squad leader) the comment @-mentions is
//! pulled in. The Zig backend had none of that — `createComment` only
//! inserted the comment row — so the "@" in a comment did nothing at all
//! while the UI announced "Starts working when sent" and the docs
//! described the whole flow.
//!
//! The comment editor writes a mention as `[@Label](mention://<kind>/<uuid>)`.
//! The server looks for exactly that form: a bare `@name` carries no id,
//! so it cannot name an agent.
//!
//! These tests run against a live PostgreSQL and skip themselves when
//! `DATABASE_URL` is unset, so `zig build test` still works on a bare
//! checkout.

const std = @import("std");
const zfinal = @import("zfinal");
const deps = @import("../../deps.zig");
const triggers = @import("triggers.zig");

const testing = std.testing;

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

/// The author of every comment in these tests. The column carries no
/// foreign key, so a fixed id is enough.
const member_id = "00000000-0000-0000-0000-0000000000aa";

fn insertWorkspace(db: *zfinal.DB, allocator: std.mem.Allocator) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO workspace (name, slug) " ++
            "VALUES ('trigger test', 'trigger-test-' || substr(md5(random()::text), 1, 8)) " ++
            "RETURNING id::text",
        &[_]zfinal.SqlParam{},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.WorkspaceInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

/// A user row. `agent.owner_id` has a foreign key to `user`, so an agent
/// with an owner needs a real one.
fn insertUser(db: *zfinal.DB, allocator: std.mem.Allocator, name: []const u8) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO \"user\" (name, email) " ++
            "VALUES ($1, $1 || '-' || substr(md5(random()::text), 1, 8) || '@example.test') " ++
            "RETURNING id::text",
        &[_]zfinal.SqlParam{.{ .text = name }},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.UserInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn insertRuntime(db: *zfinal.DB, allocator: std.mem.Allocator, workspace_id: []const u8) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO agent_runtime (workspace_id, name, runtime_mode, provider, status, last_seen_at) " ++
            "VALUES ($1::uuid, 'trigger test runtime', 'local', 'local', 'online', now()) RETURNING id::text",
        &[_]zfinal.SqlParam{.{ .text = workspace_id }},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.RuntimeInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn insertAgent(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    runtime_id: []const u8,
    name: []const u8,
    visibility: []const u8,
    owner_id: []const u8,
) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO agent (workspace_id, name, runtime_mode, runtime_id, visibility, status, owner_id) " ++
            "VALUES ($1::uuid, $2, 'local', $3::uuid, $4, 'offline', NULLIF($5, '')::uuid) " ++
            "RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = workspace_id },
            .{ .text = name },
            .{ .text = runtime_id },
            .{ .text = visibility },
            .{ .text = owner_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.AgentInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn insertIssue(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    number: []const u8,
    assignee_type: []const u8,
    assignee_id: []const u8,
) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO issue (workspace_id, title, status, priority, number, assignee_type, assignee_id, creator_type, creator_id) " ++
            "VALUES ($1::uuid, 'trigger test issue', 'todo', 'none', $2, NULLIF($3, ''), NULLIF($4, '')::uuid, 'member', $5::uuid) " ++
            "RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = workspace_id },
            .{ .text = number },
            .{ .text = assignee_type },
            .{ .text = assignee_id },
            .{ .text = member_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.IssueInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn insertComment(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    issue_id: []const u8,
    content: []const u8,
) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO comment (issue_id, workspace_id, author_type, author_id, content, type) " ++
            "VALUES ($1::uuid, $2::uuid, 'member', $3::uuid, $4, 'comment') RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = issue_id },
            .{ .text = workspace_id },
            .{ .text = member_id },
            .{ .text = content },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.CommentInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn insertSquad(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    leader_id: []const u8,
) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO squad (workspace_id, name, leader_id, creator_id) " ++
            "VALUES ($1::uuid, 'trigger test squad', $2::uuid, $2::uuid) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = workspace_id },
            .{ .text = leader_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.SquadInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

/// How many queued tasks this agent has on this issue.
fn queuedTaskCount(
    db: *zfinal.DB,
    issue_id: []const u8,
    agent_id: []const u8,
) !i64 {
    var rs = try db.queryParams(
        "SELECT count(*) FROM agent_task_queue " ++
            "WHERE issue_id = $1::uuid AND agent_id = $2::uuid AND status = 'queued'",
        &[_]zfinal.SqlParam{
            .{ .text = issue_id },
            .{ .text = agent_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.CountFailed;
    return (try rs.rows.items[0].getInt(0)) orelse 0;
}

/// The comment that triggers the agent, in the editor's own format.
fn mentionContent(allocator: std.mem.Allocator, agent_id: []const u8) ![]const u8 {
    return try std.fmt.allocPrint(
        allocator,
        "please look at this [@Walt](mention://agent/{s})",
        .{agent_id},
    );
}

test "a comment that mentions an agent queues a task for it" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);

    // The issue's assignee, and a second agent the comment mentions.
    const assignee_id = try insertAgent(db, allocator, workspace_id, runtime_id, "assignee", "workspace", "");
    defer allocator.free(assignee_id);
    const mentioned_id = try insertAgent(db, allocator, workspace_id, runtime_id, "mentioned", "workspace", "");
    defer allocator.free(mentioned_id);

    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "agent", assignee_id);
    defer allocator.free(issue_id);

    const content = try mentionContent(allocator, mentioned_id);
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );

    // The mentioned agent has a task...
    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, mentioned_id),
    );
    // ...and so does the assignee the comment was posted on.
    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, assignee_id),
    );
}

test "a comment queues a task that points back at the comment" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const agent_id = try insertAgent(db, allocator, workspace_id, runtime_id, "agent", "workspace", "");
    defer allocator.free(agent_id);
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "agent", agent_id);
    defer allocator.free(issue_id);

    const content = try mentionContent(allocator, agent_id);
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );

    var rs = try db.queryParams(
        "SELECT trigger_comment_id::text FROM agent_task_queue WHERE issue_id = $1::uuid",
        &[_]zfinal.SqlParam{.{ .text = issue_id }},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.NoTaskQueued;
    const trigger_comment = rs.rows.items[0].getText(0) orelse "";
    try testing.expectEqualStrings(comment_id, trigger_comment);
}

test "a suppressed agent is not triggered" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const agent_id = try insertAgent(db, allocator, workspace_id, runtime_id, "agent", "workspace", "");
    defer allocator.free(agent_id);
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "agent", agent_id);
    defer allocator.free(issue_id);

    const content = try mentionContent(allocator, agent_id);
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    const suppressed = [_][]const u8{agent_id};
    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
            .suppressed = &suppressed,
        },
        comment_id,
        member_id,
    );

    try testing.expectEqual(
        @as(i64, 0),
        try queuedTaskCount(db, issue_id, agent_id),
    );
}

test "an agent that already has a pending task is not triggered again" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const agent_id = try insertAgent(db, allocator, workspace_id, runtime_id, "agent", "workspace", "");
    defer allocator.free(agent_id);
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "agent", agent_id);
    defer allocator.free(issue_id);

    // The agent is already queued on this issue.
    var rs = try db.queryParams(
        "INSERT INTO agent_task_queue (agent_id, runtime_id, issue_id, status, priority) " ++
            "VALUES ($1::uuid, $2::uuid, $3::uuid, 'queued', 0) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = agent_id },
            .{ .text = runtime_id },
            .{ .text = issue_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.TaskInsertFailed;
    const pending_id = try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
    defer allocator.free(pending_id);

    const content = try mentionContent(allocator, agent_id);
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );

    // Still one task: the database allows one pending task per
    // (issue, agent).
    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, agent_id),
    );
}

test "a squad mention triggers the squad's leader" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const leader_id = try insertAgent(db, allocator, workspace_id, runtime_id, "leader", "workspace", "");
    defer allocator.free(leader_id);
    const squad_id = try insertSquad(db, allocator, workspace_id, leader_id);
    defer allocator.free(squad_id);
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "", "");
    defer allocator.free(issue_id);

    const content = try std.fmt.allocPrint(
        allocator,
        "[@The Squad](mention://squad/{s}) take a look",
        .{squad_id},
    );
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );

    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, leader_id),
    );
}

test "a private agent owned by somebody else is not triggered" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    // The agent belongs to somebody else — a real user row, because
    // `agent.owner_id` has a foreign key.
    const owner_id = try insertUser(db, allocator, "trigger test owner");
    defer allocator.free(owner_id);
    const private_id = try insertAgent(db, allocator, workspace_id, runtime_id, "private", "private", owner_id);
    defer allocator.free(private_id);
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "", "");
    defer allocator.free(issue_id);

    const content = try mentionContent(allocator, private_id);
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    // A plain member cannot hand somebody else's personal agent work.
    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );
    try testing.expectEqual(
        @as(i64, 0),
        try queuedTaskCount(db, issue_id, private_id),
    );

    // The owner can.
    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = owner_id,
            .author_role = "member",
        },
        comment_id,
        owner_id,
    );
    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, private_id),
    );
}

test "the preview resolves the same agents the comment triggers" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const agent_id = try insertAgent(db, allocator, workspace_id, runtime_id, "agent", "workspace", "");
    defer allocator.free(agent_id);
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "", "");
    defer allocator.free(issue_id);

    const content = try mentionContent(allocator, agent_id);
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    const resolved = try triggers.resolveTriggers(allocator, .{
        .workspace_id = workspace_id,
        .issue_id = issue_id,
        .content = content,
        .author_id = member_id,
        .author_role = "member",
    });
    defer triggers.freeTriggers(allocator, resolved);

    try testing.expectEqual(@as(usize, 1), resolved.len);
    try testing.expectEqualStrings(agent_id, resolved[0].id);
    try testing.expectEqualStrings(triggers.source_mention_agent, resolved[0].source);
    try testing.expectEqualStrings("agent", resolved[0].name);
}

test "a malformed mention id is ignored and the other triggers still fire" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const assignee_id = try insertAgent(db, allocator, workspace_id, runtime_id, "assignee", "workspace", "");
    defer allocator.free(assignee_id);
    const mentioned_id = try insertAgent(db, allocator, workspace_id, runtime_id, "mentioned", "workspace", "");
    defer allocator.free(mentioned_id);

    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "agent", assignee_id);
    defer allocator.free(issue_id);

    // The id looks like a uuid but is not one. The database rejects it as
    // a uuid, so it must never reach a query — and it must not take the
    // rest of the comment's triggers down with it.
    const content = try std.fmt.allocPrint(
        allocator,
        "[@Ghost](mention://agent/zzzzzzzz-2222-3333-4444-555555555555) " ++
            "and [@Walt](mention://agent/{s})",
        .{mentioned_id},
    );
    defer allocator.free(content);
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );

    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, mentioned_id),
    );
    try testing.expectEqual(
        @as(i64, 1),
        try queuedTaskCount(db, issue_id, assignee_id),
    );
}

test "a comment without mentions does not trigger anybody" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = testing.allocator;

    const workspace_id = try insertWorkspace(db, allocator);
    defer allocator.free(workspace_id);
    const runtime_id = try insertRuntime(db, allocator, workspace_id);
    defer allocator.free(runtime_id);
    const agent_id = try insertAgent(db, allocator, workspace_id, runtime_id, "agent", "workspace", "");
    defer allocator.free(agent_id);
    // The issue has no assignee.
    const issue_id = try insertIssue(db, allocator, workspace_id, "1", "", "");
    defer allocator.free(issue_id);

    const content = "just a note";
    const comment_id = try insertComment(db, allocator, workspace_id, issue_id, content);
    defer allocator.free(comment_id);

    triggers.enqueueCommentTriggers(
        allocator,
        .{
            .workspace_id = workspace_id,
            .issue_id = issue_id,
            .content = content,
            .author_id = member_id,
            .author_role = "member",
        },
        comment_id,
        member_id,
    );

    try testing.expectEqual(
        @as(i64, 0),
        try queuedTaskCount(db, issue_id, agent_id),
    );
}
