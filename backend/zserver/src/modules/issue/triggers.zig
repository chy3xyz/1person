//! Which agents a comment on an issue puts to work.
//!
//! A comment can wake agents up two ways:
//!
//!   * the issue's agent assignee is notified — a new comment is new
//!     information for the agent that owns the issue;
//!   * every agent the comment @-mentions is pulled in, and so is the
//!     leader of every squad it @-mentions.
//!
//! The comment editor writes a mention as `[@Label](mention://<kind>/<uuid>)`
//! — a markdown link that carries the target's id in the URL. That link is
//! the only form the server looks for: a bare `@name` carries no id, so it
//! cannot name an agent.
//!
//! Agent comments never trigger anything. The daemon writes those through
//! `agent_task.insertAgentComment`, a path that does not go through this
//! module — so an agent replying to an issue cannot wake itself, and two
//! agents cannot talk each other into a loop.
//!
//! The trigger preview (`POST /api/issues/:id/comments/trigger-preview`)
//! and the comment create path both resolve through here, so the chips the
//! user sees before sending name the same agents the comment will act on.
//! An agent that already has a pending task on the issue is left out of
//! both: the database allows one task per (issue, agent), so it would not
//! run a second time.

const std = @import("std");
const zfinal = @import("zfinal");
const common_mem = @import("../../common/mem.zig");
const deps = @import("../../deps.zig");
const model = @import("model.zig");

const SqlParam = zfinal.SqlParam;
const log = std.log.scoped(.issue_triggers);

pub const source_issue_assignee = "issue_assignee";
pub const source_mention_agent = "mention_agent";
pub const source_mention_squad_leader = "mention_squad_leader";

/// One agent a comment puts to work.
pub const TriggerAgent = struct {
    /// The agent's id.
    id: []const u8,
    /// The agent's display name.
    name: []const u8,
    /// The agent's avatar, when it has one.
    avatar_url: ?[]const u8,
    /// Which rule picked this agent: `issue_assignee`, `mention_agent` or
    /// `mention_squad_leader`.
    source: []const u8,
    /// The runtime the agent runs on. Empty when the agent has none.
    runtime_id: []const u8,

    fn deinit(self: TriggerAgent, allocator: std.mem.Allocator) void {
        allocator.free(self.id);
        allocator.free(self.name);
        if (self.avatar_url) |a| allocator.free(a);
        allocator.free(self.runtime_id);
    }
};

/// Free a trigger list and the list itself.
pub fn freeTriggers(allocator: std.mem.Allocator, list: []TriggerAgent) void {
    for (list) |t| t.deinit(allocator);
    allocator.free(list);
}

/// What the resolver needs to know about the comment.
pub const ResolveInput = struct {
    workspace_id: []const u8,
    issue_id: []const u8,
    /// The comment body — the mentions are read out of it.
    content: []const u8,
    /// The comment author, a member id.
    author_id: []const u8 = "",
    /// The author's role in the workspace: "owner", "admin" or "member".
    author_role: []const u8 = "member",
    /// Agent ids the author suppressed for this comment. The preview
    /// passes none: the client owns the suppression toggles and applies
    /// them itself.
    suppressed: []const []const u8 = &.{},
};

/// The kinds of target a mention link can name.
pub const MentionKind = enum {
    agent,
    squad,

    fn parse(s: []const u8) ?MentionKind {
        if (std.mem.eql(u8, s, "agent")) return .agent;
        if (std.mem.eql(u8, s, "squad")) return .squad;
        return null;
    }
};

/// A mention link found in a comment body. The id borrows from the body.
pub const Mention = struct {
    kind: MentionKind,
    id: []const u8,
};

/// Find every mention link in a comment body.
///
/// Only the editor's own form counts — `[@Label](mention://<kind>/<uuid>)`:
/// the id has to be in the link, otherwise there is nothing to resolve. A
/// link whose label was escaped (`\[@Label](...)`) is literal text, not a
/// mention, and is skipped.
///
/// The returned list is owned by the caller; the ids inside it borrow from
/// `content`.
pub fn parseMentions(allocator: std.mem.Allocator, content: []const u8) ![]Mention {
    var out: std.ArrayList(Mention) = .empty;
    errdefer out.deinit(allocator);

    const marker = "mention://";
    var idx: usize = 0;
    while (std.mem.indexOfPos(u8, content, idx, marker)) |pos| {
        idx = pos + marker.len;
        // The mention has to be a markdown link: `](mention://...)`.
        if (pos < 2 or content[pos - 1] != '(' or content[pos - 2] != ']') continue;
        if (isEscapedLabel(content, pos)) continue;

        const kind_start = idx;
        const kind_end = std.mem.indexOfScalarPos(u8, content, kind_start, '/') orelse continue;
        const id_start = kind_end + 1;
        const id_end = std.mem.indexOfScalarPos(u8, content, id_start, ')') orelse continue;
        const kind = MentionKind.parse(content[kind_start..kind_end]) orelse continue;
        const id = content[id_start..id_end];
        if (!looksLikeUuid(id)) continue;

        try out.append(allocator, .{ .kind = kind, .id = id });
        idx = id_end;
    }
    return out.toOwnedSlice(allocator);
}

/// Free a mention list.
pub fn freeMentions(allocator: std.mem.Allocator, list: []Mention) void {
    allocator.free(list);
}

/// Is the label of this mention link escaped (`\[@Label](...)`)? Then it is
/// literal text the author typed, not a mention.
fn isEscapedLabel(content: []const u8, link_pos: usize) bool {
    // `link_pos` points at "mention://". The markdown link ends with `](`
    // right before it, and the label's opening bracket is before that.
    var i = link_pos;
    while (i > 0) {
        i -= 1;
        if (content[i] == '[') {
            // The label's opening bracket. An escaped one is preceded by
            // a backslash and renders as literal text.
            return i > 0 and content[i - 1] == '\\';
        }
        // The bracket that closes the label sits right before the link's
        // `(` — keep looking past it. Any other closing bracket means the
        // link has no label of its own.
        if (content[i] == ']' and i != link_pos - 2) return false;
    }
    return false;
}

/// Is this the shape of a PostgreSQL uuid?
///
/// Hex digits only: the ids are cast with `$1::uuid`, and a string that
/// looks like a uuid but is not one would make the whole query fail — the
/// database would reject the cast and take the other triggers down with it.
fn looksLikeUuid(s: []const u8) bool {
    if (s.len != 36) return false;
    var i: usize = 0;
    while (i < 36) : (i += 1) {
        const c = s[i];
        if (i == 8 or i == 13 or i == 18 or i == 23) {
            if (c != '-') return false;
        } else if (!std.ascii.isHex(c)) {
            return false;
        }
    }
    return true;
}

fn isAdminLike(role: []const u8) bool {
    return std.mem.eql(u8, role, "owner") or std.mem.eql(u8, role, "admin");
}

fn isSuppressed(suppressed: []const []const u8, agent_id: []const u8) bool {
    for (suppressed) |s| {
        if (std.mem.eql(u8, s, agent_id)) return true;
    }
    return false;
}

const AgentRow = struct {
    id: []const u8,
    name: []const u8,
    avatar_url: ?[]const u8,
    runtime_id: []const u8,
    visibility: []const u8,
    owner_id: []const u8,
};

fn freeAgentRow(allocator: std.mem.Allocator, row: AgentRow) void {
    allocator.free(row.id);
    allocator.free(row.name);
    if (row.avatar_url) |a| allocator.free(a);
    allocator.free(row.runtime_id);
    allocator.free(row.visibility);
    allocator.free(row.owner_id);
}

/// Load an agent of this workspace that can be put to work.
///
/// Returns null when the agent does not exist here, is archived, or has no
/// runtime — a task without a runtime would never be claimed.
fn loadAgent(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    agent_id: []const u8,
) !?AgentRow {
    var rs = try db.queryParams(
        "SELECT name, runtime_id, visibility, owner_id, avatar_url " ++
            "FROM agent WHERE id = $1::uuid AND workspace_id = $2::uuid " ++
            "AND archived_at IS NULL",
        &[_]SqlParam{
            .{ .text = agent_id },
            .{ .text = workspace_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return null;

    const row = &rs.rows.items[0];
    const runtime_raw = row.getText(1) orelse "";
    if (runtime_raw.len == 0) return null;

    return AgentRow{
        .id = try allocator.dupe(u8, agent_id),
        .name = try allocator.dupe(u8, row.getText(0) orelse ""),
        .avatar_url = if (row.getText(4)) |a| try allocator.dupe(u8, a) else null,
        .runtime_id = try allocator.dupe(u8, runtime_raw),
        .visibility = try allocator.dupe(u8, row.getText(2) orelse "workspace"),
        .owner_id = try allocator.dupe(u8, row.getText(3) orelse ""),
    };
}

/// The issue's agent assignee, when it has one.
fn issueAssigneeAgentId(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    issue_id: []const u8,
) !?[]const u8 {
    var rs = try db.queryParams(
        "SELECT assignee_type, assignee_id FROM issue WHERE id = $1::uuid AND workspace_id = $2::uuid",
        &[_]SqlParam{
            .{ .text = issue_id },
            .{ .text = workspace_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return null;

    const row = &rs.rows.items[0];
    const atype = row.getText(0) orelse "";
    if (!std.mem.eql(u8, atype, "agent")) return null;
    const aid = row.getText(1) orelse "";
    if (aid.len == 0) return null;
    return try allocator.dupe(u8, aid);
}

/// The agent that leads a squad, when the squad is still there.
fn squadLeaderId(
    db: *zfinal.DB,
    allocator: std.mem.Allocator,
    workspace_id: []const u8,
    squad_id: []const u8,
) !?[]const u8 {
    var rs = try db.queryParams(
        "SELECT leader_id FROM squad WHERE id = $1::uuid AND workspace_id = $2::uuid AND archived_at IS NULL",
        &[_]SqlParam{
            .{ .text = squad_id },
            .{ .text = workspace_id },
        },
    );
    defer rs.deinit();
    if (rs.rows.items.len == 0) return null;
    const leader = rs.rows.items[0].getText(0) orelse "";
    if (leader.len == 0) return null;
    return try allocator.dupe(u8, leader);
}

/// Does this agent already have a task in flight on this issue?
///
/// The database enforces one pending task per (issue, agent) — see the
/// `idx_one_pending_task_per_issue_agent` index. Checking it here keeps
/// the preview honest: an agent that is already queued is not going to be
/// triggered again.
fn hasPendingTask(
    db: *zfinal.DB,
    issue_id: []const u8,
    agent_id: []const u8,
) !bool {
    var rs = try db.queryParams(
        "SELECT 1 FROM agent_task_queue " ++
            "WHERE issue_id = $1::uuid AND agent_id = $2::uuid " ++
            "AND status IN ('queued', 'dispatched') LIMIT 1",
        &[_]SqlParam{
            .{ .text = issue_id },
            .{ .text = agent_id },
        },
    );
    defer rs.deinit();
    return rs.rows.items.len > 0;
}

/// Can this author put this agent to work?
///
/// A private agent belongs to its owner: only the owner and the
/// workspace admins can hand it work. That is the same rule the
/// assignment path follows (`canAssignAgentToIssue` on the client), so a
/// crafted request cannot use a comment to wake someone else's personal
/// agent.
fn canTriggerAgent(input: ResolveInput, agent: AgentRow) bool {
    if (std.mem.eql(u8, agent.visibility, "private")) {
        if (isAdminLike(input.author_role)) return true;
        return agent.owner_id.len > 0 and std.mem.eql(u8, agent.owner_id, input.author_id);
    }
    return true;
}

/// Resolve the agents a comment on this issue puts to work.
///
/// Returns an empty list when there is no database — the in-memory
/// fallback has no agent tasks to queue.
pub fn resolveTriggers(allocator: std.mem.Allocator, input: ResolveInput) ![]TriggerAgent {
    const db = common_mem.borrowDb() orelse return &.{};
    defer deps.releaseBack(db);

    var out: std.ArrayList(TriggerAgent) = .empty;
    errdefer {
        for (out.items) |t| t.deinit(allocator);
        out.deinit(allocator);
    }

    // Candidates, in the order they are considered: the issue's assignee
    // first, then the mentions in the order they appear in the body.
    const Candidate = struct {
        id: []const u8,
        source: []const u8,
    };
    var candidates: std.ArrayList(Candidate) = .empty;
    defer {
        for (candidates.items) |c| allocator.free(c.id);
        candidates.deinit(allocator);
    }

    if (try issueAssigneeAgentId(db, allocator, input.workspace_id, input.issue_id)) |id| {
        try candidates.append(allocator, .{ .id = id, .source = source_issue_assignee });
    }

    const mentions = try parseMentions(allocator, input.content);
    defer freeMentions(allocator, mentions);
    for (mentions) |m| {
        switch (m.kind) {
            .agent => try candidates.append(allocator, .{
                .id = try allocator.dupe(u8, m.id),
                .source = source_mention_agent,
            }),
            .squad => {
                const leader = squadLeaderId(db, allocator, input.workspace_id, m.id) catch |err| {
                    log.warn("squad {s} could not be read ({s})", .{ m.id, @errorName(err) });
                    continue;
                } orelse continue;
                try candidates.append(allocator, .{ .id = leader, .source = source_mention_squad_leader });
            },
        }
    }

    for (candidates.items) |cand| {
        // The same agent can be reached twice — the assignee can also be
        // mentioned. It is listed once, under the first rule that found it.
        var seen = false;
        for (out.items) |t| {
            if (std.mem.eql(u8, t.id, cand.id)) {
                seen = true;
                break;
            }
        }
        if (seen) continue;
        if (isSuppressed(input.suppressed, cand.id)) continue;

        // One candidate that cannot be read must not silence the others —
        // the issue's agent assignee is still owed a task.
        const agent = loadAgent(db, allocator, input.workspace_id, cand.id) catch |err| {
            log.warn("trigger candidate {s} could not be read ({s})", .{ cand.id, @errorName(err) });
            continue;
        } orelse continue;
        if (!canTriggerAgent(input, agent)) {
            freeAgentRow(allocator, agent);
            continue;
        }
        if (try hasPendingTask(db, input.issue_id, cand.id)) {
            freeAgentRow(allocator, agent);
            continue;
        }

        try out.append(allocator, .{
            .id = agent.id,
            .name = agent.name,
            .avatar_url = agent.avatar_url,
            .source = cand.source,
            .runtime_id = agent.runtime_id,
        });
        // The visibility and the owner only decided whether this agent may
        // be triggered; the trigger itself does not carry them.
        allocator.free(agent.visibility);
        allocator.free(agent.owner_id);
    }

    return out.toOwnedSlice(allocator);
}

/// Queue a task for every agent this comment puts to work.
///
/// Best-effort: a failed enqueue never fails the comment — the comment is
/// saved either way, and the user can still hand the issue to the agent
/// by assigning it.
pub fn enqueueCommentTriggers(
    allocator: std.mem.Allocator,
    input: ResolveInput,
    comment_id: []const u8,
    initiator_id: []const u8,
) void {
    const triggers = resolveTriggers(allocator, input) catch |err| {
        log.warn("comment {s}: resolving triggers failed ({s})", .{ comment_id, @errorName(err) });
        return;
    };
    defer freeTriggers(allocator, triggers);

    for (triggers) |t| {
        const task_id = model.enqueueAgentTask(
            allocator,
            t.id,
            t.runtime_id,
            input.issue_id,
            initiator_id,
            comment_id,
        ) orelse continue;
        allocator.free(task_id);
        log.info("comment {s} queued a task for agent {s} ({s})", .{ comment_id, t.id, t.source });
    }
}

// ──────────────────────────────────────────────────────────────────────
// Tests
// ──────────────────────────────────────────────────────────────────────

const testing = std.testing;

test "parseMentions finds the editor's mention links" {
    const content =
        "hey [@Walt](mention://agent/11111111-2222-3333-4444-555555555555) " ++
        "and [@The Squad](mention://squad/66666666-7777-8888-9999-aaaaaaaaaaaa)";
    const mentions = try parseMentions(testing.allocator, content);
    defer freeMentions(testing.allocator, mentions);
    try testing.expectEqual(@as(usize, 2), mentions.len);
    try testing.expectEqual(MentionKind.agent, mentions[0].kind);
    try testing.expectEqualStrings("11111111-2222-3333-4444-555555555555", mentions[0].id);
    try testing.expectEqual(MentionKind.squad, mentions[1].kind);
    try testing.expectEqualStrings("66666666-7777-8888-9999-aaaaaaaaaaaa", mentions[1].id);
}

test "parseMentions ignores anything that is not a mention link" {
    // A bare @name carries no id, an issue link names no agent, and an
    // escaped label is literal text.
    const content =
        "ping @walt and [MUL-1](mention://issue/11111111-2222-3333-4444-555555555555) " ++
        "plus \\[@Walt](mention://agent/11111111-2222-3333-4444-555555555555)";
    const mentions = try parseMentions(testing.allocator, content);
    defer freeMentions(testing.allocator, mentions);
    try testing.expectEqual(@as(usize, 0), mentions.len);
}

test "parseMentions ignores a mention whose id is not a uuid" {
    const content = "[@Walt](mention://agent/not-a-uuid)";
    const mentions = try parseMentions(testing.allocator, content);
    defer freeMentions(testing.allocator, mentions);
    try testing.expectEqual(@as(usize, 0), mentions.len);
}

test "parseMentions ignores a mention whose id only looks like a uuid" {
    // The ids are cast with `$1::uuid`. A string that is uuid-shaped but
    // not hexadecimal would make the database reject the cast, so it must
    // never get past this check.
    const content = "[@Walt](mention://agent/zzzzzzzz-2222-3333-4444-555555555555)";
    const mentions = try parseMentions(testing.allocator, content);
    defer freeMentions(testing.allocator, mentions);
    try testing.expectEqual(@as(usize, 0), mentions.len);
}
