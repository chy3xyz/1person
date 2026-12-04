//! Regression coverage for the rerun path.
//!
//! The execution log's "retry" button calls `POST /api/issues/{id}/rerun`.
//! For a long time that endpoint only put the issue back into `todo` and
//! stopped there: no agent task was queued, so the agent never ran again
//! and the button did nothing a user could see. The button's whole point
//! is a second run, so the endpoint now queues a fresh task the same way
//! an assignment does.
//!
//! The target agent is the one that ran the task the user clicked (the
//! button sends that task id), and the issue's current agent assignee when
//! the request names no task. An archived agent gets no task — the queue
//! is runtime-scoped, and a deleted agent has no runtime to serve it.
//!
//! These tests run against a live PostgreSQL and skip themselves when
//! `DATABASE_URL` is unset, so `zig build test` still works on a bare
//! checkout.

const std = @import("std");
const zfinal = @import("zfinal");
const deps = @import("../../deps.zig");
const model = @import("model.zig");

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

/// The fixtures a rerun needs: a workspace, a runtime an agent is bound
/// to, the agent, and an issue assigned to that agent.
const Fixture = struct {
    workspace_id: []const u8,
    runtime_id: []const u8,
    agent_id: []const u8,
    issue_id: []const u8,

    fn deinit(self: Fixture, allocator: std.mem.Allocator, db: *zfinal.DB) void {
        // The issue cascades into agent_task_queue, the agent into the
        // runtime rows, and the workspace into everything else.
        _ = db.execParams(
            "DELETE FROM workspace WHERE id = $1::uuid",
            &[_]zfinal.SqlParam{.{ .text = self.workspace_id }},
        ) catch {};
        allocator.free(self.workspace_id);
        allocator.free(self.runtime_id);
        allocator.free(self.agent_id);
        allocator.free(self.issue_id);
    }
};

fn insertFixture(db: *zfinal.DB, allocator: std.mem.Allocator) !Fixture {
    var rs = try db.queryParams(
        "INSERT INTO workspace (name, slug) " ++
            "VALUES ('rerun test', 'rerun-test-' || substr(md5(random()::text), 1, 8)) " ++
            "RETURNING id::text",
        &[_]zfinal.SqlParam{},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.WorkspaceInsertFailed;
    const workspace_id = try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");

    errdefer allocator.free(workspace_id);
    var rs2 = try db.queryParams(
        "INSERT INTO agent_runtime (workspace_id, name, runtime_mode, provider, status, last_seen_at) " ++
            "VALUES ($1::uuid, 'rerun test runtime', 'local', 'local', 'online', now()) RETURNING id::text",
        &[_]zfinal.SqlParam{.{ .text = workspace_id }},
    );
    defer rs2.deinit();
    if (rs2.rows.items.len == 0) return error.RuntimeInsertFailed;
    const runtime_id = try allocator.dupe(u8, rs2.rows.items[0].getText(0) orelse "");

    errdefer allocator.free(runtime_id);
    var rs3 = try db.queryParams(
        "INSERT INTO agent (workspace_id, name, runtime_mode, runtime_id, visibility, status) " ++
            "VALUES ($1::uuid, 'rerun test agent', 'local', $2::uuid, 'workspace', 'offline') RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = workspace_id },
            .{ .text = runtime_id },
        },
    );
    defer rs3.deinit();
    if (rs3.rows.items.len == 0) return error.AgentInsertFailed;
    const agent_id = try allocator.dupe(u8, rs3.rows.items[0].getText(0) orelse "");

    errdefer allocator.free(agent_id);
    var rs4 = try db.queryParams(
        "INSERT INTO issue (workspace_id, title, status, priority, number, assignee_type, assignee_id, creator_type, creator_id) " ++
            "VALUES ($1::uuid, 'rerun test issue', 'todo', 'none', 1, 'agent', $2::uuid, 'member', $2::uuid) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = workspace_id },
            .{ .text = agent_id },
        },
    );
    defer rs4.deinit();
    if (rs4.rows.items.len == 0) return error.IssueInsertFailed;
    const issue_id = try allocator.dupe(u8, rs4.rows.items[0].getText(0) orelse "");

    return .{
        .workspace_id = workspace_id,
        .runtime_id = runtime_id,
        .agent_id = agent_id,
        .issue_id = issue_id,
    };
}

/// Insert an agent task row in a given state.
fn insertTask(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    fixture: Fixture,
    status: []const u8,
) ![]const u8 {
    var rs = try db.queryParams(
        "INSERT INTO agent_task_queue (agent_id, runtime_id, issue_id, status, priority) " ++
            "VALUES ($1::uuid, $2::uuid, $3::uuid, $4, 0) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = fixture.agent_id },
            .{ .text = fixture.runtime_id },
            .{ .text = fixture.issue_id },
            .{ .text = status },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.TaskInsertFailed;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn taskStatus(db: *zfinal.DB, allocator: std.mem.Allocator, task_id: []const u8) ![]const u8 {
    var rs = try db.queryParams(
        "SELECT status FROM agent_task_queue WHERE id = $1::uuid",
        &[_]zfinal.SqlParam{.{ .text = task_id }},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.TaskRowMissing;
    return try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
}

fn countQueuedTasks(db: *zfinal.DB, fixture: Fixture) !i64 {
    var rs = try db.queryParams(
        "SELECT count(*) FROM agent_task_queue WHERE issue_id = $1::uuid AND status = 'queued'",
        &[_]zfinal.SqlParam{.{ .text = fixture.issue_id }},
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return error.CountFailed;
    return (try rs.rows.items[0].getInt(0)) orelse 0;
}

test "a rerun queues a fresh agent task for the issue's agent" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    // The task the user clicked: it already failed.
    const failed_id = try insertTask(db, allocator, fixture, "failed");
    defer allocator.free(failed_id);

    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        failed_id,
        "agent",
        fixture.agent_id,
        "00000000-0000-0000-0000-000000000000",
    ) orelse return error.NoTaskQueued;
    defer allocator.free(new_task_id);

    // The new task is queued for the same agent and issue.
    const new_status = try taskStatus(db, allocator, new_task_id);
    defer allocator.free(new_status);
    try std.testing.expectEqualStrings("queued", new_status);

    // The failed task keeps its own state — a rerun adds a run, it does
    // not rewrite history.
    const failed_status = try taskStatus(db, allocator, failed_id);
    defer allocator.free(failed_status);
    try std.testing.expectEqualStrings("failed", failed_status);
}

test "a rerun that names a task targets the agent that ran it" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    // A second agent, bound to its own runtime, with a task on the issue.
    var rs = try db.queryParams(
        "INSERT INTO agent_runtime (workspace_id, name, runtime_mode, provider, status, last_seen_at) " ++
            "VALUES ($1::uuid, 'other runtime', 'local', 'local', 'online', now()) RETURNING id::text",
        &[_]zfinal.SqlParam{.{ .text = fixture.workspace_id }},
    );
    defer rs.deinit();
    const other_runtime_id = try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_runtime_id);

    var rs2 = try db.queryParams(
        "INSERT INTO agent (workspace_id, name, runtime_mode, runtime_id, visibility, status) " ++
            "VALUES ($1::uuid, 'other agent', 'local', $2::uuid, 'workspace', 'offline') RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = fixture.workspace_id },
            .{ .text = other_runtime_id },
        },
    );
    defer rs2.deinit();
    const other_agent_id = try allocator.dupe(u8, rs2.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_agent_id);

    var rs3 = try db.queryParams(
        "INSERT INTO agent_task_queue (agent_id, runtime_id, issue_id, status, priority) " ++
            "VALUES ($1::uuid, $2::uuid, $3::uuid, 'failed', 0) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = other_agent_id },
            .{ .text = other_runtime_id },
            .{ .text = fixture.issue_id },
        },
    );
    defer rs3.deinit();
    const other_task_id = try allocator.dupe(u8, rs3.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_task_id);

    // The issue is assigned to the first agent, but the rerun names the
    // task the other agent ran — that agent is the one that repeats.
    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        other_task_id,
        "agent",
        fixture.agent_id,
        "00000000-0000-0000-0000-000000000000",
    ) orelse return error.NoTaskQueued;
    defer allocator.free(new_task_id);

    var rs4 = try db.queryParams(
        "SELECT agent_id FROM agent_task_queue WHERE id = $1::uuid",
        &[_]zfinal.SqlParam{.{ .text = new_task_id }},
    );
    defer rs4.deinit();
    const owner = rs4.rows.items[0].getText(0) orelse "";
    try std.testing.expectEqualStrings(other_agent_id, owner);
}

test "a rerun replaces the agent's own queued run instead of stacking one" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    const failed_id = try insertTask(db, allocator, fixture, "failed");
    defer allocator.free(failed_id);
    const queued_id = try insertTask(db, allocator, fixture, "queued");
    defer allocator.free(queued_id);

    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        failed_id,
        "agent",
        fixture.agent_id,
        "00000000-0000-0000-0000-000000000000",
    ) orelse return error.NoTaskQueued;
    defer allocator.free(new_task_id);

    // The earlier queued run is cancelled, so clicking retry twice leaves
    // one run behind instead of two.
    const queued_status = try taskStatus(db, allocator, queued_id);
    defer allocator.free(queued_status);
    try std.testing.expectEqualStrings("cancelled", queued_status);

    try std.testing.expectEqual(@as(i64, 1), try countQueuedTasks(db, fixture));
}

test "a rerun clears a dispatched task too — it holds the same unique slot" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    const failed_id = try insertTask(db, allocator, fixture, "failed");
    defer allocator.free(failed_id);
    const dispatched_id = try insertTask(db, allocator, fixture, "dispatched");
    defer allocator.free(dispatched_id);

    // The database has one pending task per issue and agent, and
    // `dispatched` is one of the two states that index covers. Leaving it
    // in place would make the insert fail, and the rerun would silently
    // do nothing.
    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        failed_id,
        "agent",
        fixture.agent_id,
        "00000000-0000-0000-0000-000000000000",
    ) orelse return error.NoTaskQueued;
    defer allocator.free(new_task_id);

    const dispatched_status = try taskStatus(db, allocator, dispatched_id);
    defer allocator.free(dispatched_status);
    try std.testing.expectEqualStrings("cancelled", dispatched_status);

    try std.testing.expectEqual(@as(i64, 1), try countQueuedTasks(db, fixture));
}

test "a rerun leaves another agent's pending task alone" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    // A second agent with its own runtime and its own pending task on the
    // same issue: the unique index is per issue *and* agent, so the two
    // can coexist and a rerun of one must not cancel the other.
    var rs = try db.queryParams(
        "INSERT INTO agent_runtime (workspace_id, name, runtime_mode, provider, status, last_seen_at) " ++
            "VALUES ($1::uuid, 'other runtime', 'local', 'local', 'online', now()) RETURNING id::text",
        &[_]zfinal.SqlParam{.{ .text = fixture.workspace_id }},
    );
    defer rs.deinit();
    const other_runtime_id = try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_runtime_id);

    var rs2 = try db.queryParams(
        "INSERT INTO agent (workspace_id, name, runtime_mode, runtime_id, visibility, status) " ++
            "VALUES ($1::uuid, 'other agent', 'local', $2::uuid, 'workspace', 'offline') RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = fixture.workspace_id },
            .{ .text = other_runtime_id },
        },
    );
    defer rs2.deinit();
    const other_agent_id = try allocator.dupe(u8, rs2.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_agent_id);

    var rs3 = try db.queryParams(
        "INSERT INTO agent_task_queue (agent_id, runtime_id, issue_id, status, priority) " ++
            "VALUES ($1::uuid, $2::uuid, $3::uuid, 'queued', 0) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = other_agent_id },
            .{ .text = other_runtime_id },
            .{ .text = fixture.issue_id },
        },
    );
    defer rs3.deinit();
    const other_task_id = try allocator.dupe(u8, rs3.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_task_id);

    const failed_id = try insertTask(db, allocator, fixture, "failed");
    defer allocator.free(failed_id);

    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        failed_id,
        "agent",
        fixture.agent_id,
        "00000000-0000-0000-0000-000000000000",
    ) orelse return error.NoTaskQueued;
    defer allocator.free(new_task_id);

    const other_status = try taskStatus(db, allocator, other_task_id);
    defer allocator.free(other_status);
    try std.testing.expectEqualStrings("queued", other_status);
}

test "a rerun of an archived agent queues nothing" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    _ = db.execParams(
        "UPDATE agent SET archived_at = now() WHERE id = $1::uuid",
        &[_]zfinal.SqlParam{.{ .text = fixture.agent_id }},
    ) catch {};

    const failed_id = try insertTask(db, allocator, fixture, "failed");
    defer allocator.free(failed_id);

    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        failed_id,
        "agent",
        fixture.agent_id,
        "00000000-0000-0000-0000-000000000000",
    );
    try std.testing.expect(new_task_id == null);
    try std.testing.expectEqual(@as(i64, 0), try countQueuedTasks(db, fixture));
}

test "a rerun of an issue without an agent assignee queues nothing" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    _ = db.execParams(
        "UPDATE issue SET assignee_type = 'member', assignee_id = NULL WHERE id = $1::uuid",
        &[_]zfinal.SqlParam{.{ .text = fixture.issue_id }},
    ) catch {};

    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        null,
        "member",
        null,
        "00000000-0000-0000-0000-000000000000",
    );
    try std.testing.expect(new_task_id == null);
}

test "a task id from another issue does not target that issue's agent" {
    const db = (try testDb()) orelse return error.SkipZigTest;
    defer deps.releaseBack(db);
    const allocator = std.testing.allocator;

    const fixture = try insertFixture(db, allocator);
    defer fixture.deinit(allocator, db);

    // A second issue in the same workspace, with a task of its own.
    var rs = try db.queryParams(
        "INSERT INTO issue (workspace_id, title, status, priority, number, assignee_type, assignee_id, creator_type, creator_id) " ++
            "VALUES ($1::uuid, 'other issue', 'todo', 'none', 2, 'agent', $2::uuid, 'member', $2::uuid) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = fixture.workspace_id },
            .{ .text = fixture.agent_id },
        },
    );
    defer rs.deinit();
    const other_issue_id = try allocator.dupe(u8, rs.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_issue_id);

    var rs2 = try db.queryParams(
        "INSERT INTO agent_task_queue (agent_id, runtime_id, issue_id, status, priority) " ++
            "VALUES ($1::uuid, $2::uuid, $3::uuid, 'failed', 0) RETURNING id::text",
        &[_]zfinal.SqlParam{
            .{ .text = fixture.agent_id },
            .{ .text = fixture.runtime_id },
            .{ .text = other_issue_id },
        },
    );
    defer rs2.deinit();
    const other_task_id = try allocator.dupe(u8, rs2.rows.items[0].getText(0) orelse "");
    defer allocator.free(other_task_id);

    // The task id belongs to another issue: it must not resolve to an
    // agent here, so the rerun falls back to the issue's own assignee —
    // and with no assignee of its own, nothing is queued.
    const new_task_id = model.enqueueRerunAgentTask(
        allocator,
        fixture.workspace_id,
        fixture.issue_id,
        other_task_id,
        null,
        null,
        "00000000-0000-0000-0000-000000000000",
    );
    try std.testing.expect(new_task_id == null);
    try std.testing.expectEqual(@as(i64, 0), try countQueuedTasks(db, fixture));
}
