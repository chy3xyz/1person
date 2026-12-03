# CLI and Agent Daemon Guide

The `1person` CLI connects your local machine to 1Person. It handles authentication, workspace management, issue tracking, and runs the agent daemon that executes AI tasks locally.

> **Implementation status.** The shipped binary is the Zig `1p` CLI
> (`backend/zserver/zig-out/bin/1p`; the install script installs that same
> program as `1person`). It implements exactly these ten flat commands:
> `config`, `login`, `pair`, `daemon`, `workspaces`, `agents`, `agent`,
> `issues`, `update`, `version`.
>
> **Shipped today.** Email verification-code login — `1p login` asks the
> server to mail a code and stores the session token in
> `~/.config/1person/config.json`; there is no browser OAuth flow.
> Workspace-bound daemon tokens (`1p pair`). A foreground daemon that
> registers **one** runtime, heartbeats every 30 s, holds a WebSocket and
> polls for tasks every 15 s. Automatic detection of the local agent CLI
> (opencode → claude → codex → dsh → pi, overridable with
> `ONEPERSON_AGENT_PROVIDER`) — and the daemon **does** drive that CLI: a
> claimed agent task spawns the local CLI in a private git worktree, or in
> an empty private directory when the task only has to produce text.
>
> **Not yet in the Zig build.** The `setup` wizard. Daemon lifecycle
> subcommands — the daemon runs in the foreground and Ctrl-C stops it. A
> writable `config` command (`1p config` only prints the resolved file).
> Profiles and profile-scoped config directories. A stored "current
> workspace" — workspace-scoped commands take `--workspace_id` instead.
> Workspace auto-discovery on login. The workspace garbage collector.
>
> The `models` task reports an empty list because no local model runtime is
> bundled yet — that is unrelated to the agent-CLI execution path above,
> which does run tasks.
>
> Milestone-by-milestone status: `backend/docs/zig-daemon-plan.md`.

## Installation

### Homebrew (macOS/Linux)

```bash
brew install chy3xyz/tap/1person
```

> **Not available yet.** The `chy3xyz/tap` Homebrew tap is not published, so
> this command fails today. Build from source below until the tap ships.

### Build from Source

```bash
git clone https://github.com/chy3xyz/1person.git
cd 1person
make build
cp backend/zserver/zig-out/bin/1p /usr/local/bin/1person
```

`make build` produces the CLI as `1p`; the last line installs that same
program under the name `1person`. The program prints itself as `1p` either
way (`1p version` → `1p <version> (commit: …)`).

### Update

```bash
brew upgrade chy3xyz/tap/1person
```

> **Not available yet.** The tap is not published — see *Homebrew* above.

For install script or manual installs, use:

```bash
1person update
```

`1person update` reads `version.txt` from the release base, downloads the platform binary, checks its executable magic and the optional `.sha256` sibling, and installs it to `--target` (`--from` points at another release base URL). Without `--target` it stops with `no target path … — pass --target`. No CLI release is published yet, so there is nothing to download today.

## Quick Start

```bash
# 1. Authenticate with an email verification code
1person login --server_url http://localhost:8080 --email you@example.com --code 123456

# 2. Mint a workspace-bound daemon token
1person pair --workspace_id <workspace-uuid>

# 3. Run the agent daemon (foreground; Ctrl-C stops it)
1person daemon --runtime_id <runtime-uuid>
```

`--runtime_id` is the id of the runtime this daemon serves, and you choose
it: any UUID works — the daemon registers that runtime on the server, so
there is no runtime to create first. `make daemon DAEMON_RUNTIME_ID=<uuid>`
wraps the same call. Both credentials are stored in
`~/.config/1person/config.json` (mode 0600), so `login` and `pair` run once
per machine.

## Authentication

### Log in with an email verification code

```bash
1person login --server_url http://localhost:8080 --email you@example.com --code 123456
```

`--server_url` defaults to `http://localhost:8080`; `--email` and `--code`
are prompted for when omitted. The CLI requests the code itself, exchanges
it for a session token, and stores the token in
`~/.config/1person/config.json` (mode 0600).

A self-hosted server without SMTP delivery prints the code in its log
(`info(auth_service): login code for <email>: …`). A server started with
`ONEPERSON_DEV_VERIFICATION_CODE` accepts that fixed code.

### Check Status

```bash
1person config
```

Shows the resolved config file, the server URL, whether a session token is
set, and how many daemon tokens are stored.

### Logout

There is no `logout` subcommand yet. Delete the token from
`~/.config/1person/config.json` (or the whole file) to end the session.

## Agent Daemon

The daemon is the local agent runtime. It registers with the 1Person server,
holds a WebSocket open, sends heartbeats, and claims tasks for the runtime
it serves.

### Start

```bash
1person daemon --runtime_id <runtime-uuid> [--workspace_id <workspace-uuid>]
```

The daemon runs in the foreground; Ctrl-C (SIGINT) or SIGTERM stops it
cleanly and deregisters it. `make daemon DAEMON_RUNTIME_ID=<uuid>` wraps
the same call. `--claim_ms` and `--heartbeat_ms` tune the poll and
heartbeat intervals.

### Stop

Send Ctrl-C to the foreground process, or `kill <pid>`.

### Status

There is no separate status command — the daemon prints its lifecycle to stdout:

```
daemon registered: daemon_id=… runtime_id=…
daemon websocket connected
CLAIMED task id=… type=…
```

`1person config` shows the stored credentials. The server records the
daemon's heartbeat, so the runtime shows as online in the console while
the daemon is running.

### Logs

Logs go to stdout. Redirect them when running detached:

```bash
mkdir -p ~/.1person
1person daemon --runtime_id <runtime-uuid> >> ~/.1person/daemon.log 2>&1
```

### Supported Agents

The daemon spawns the agent CLI itself, so only the CLIs below can run a
task. It detects them at start-up and registers the runtime under the one
it found.

| CLI | Command | Description |
|-----|---------|-------------|
| [OpenCode](https://opencode.ai) | `opencode` | Open-source coding agent; answers without a paid subscription |
| [Claude Code](https://docs.anthropic.com/en/docs/claude-code) | `claude` | Anthropic's coding agent |
| [Codex](https://github.com/openai/codex) | `codex` | OpenAI's coding agent |
| [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) | `dsh` | DeepSeek's agent harness, driven through its headless profile |
| [Pi](https://pi.dev/) | `pi` | Pi coding agent |

The first CLI in that order that actually runs wins — and that order is
the product's, not the user's. `ONEPERSON_AGENT_PROVIDER` names the one to
use instead:

```bash
ONEPERSON_AGENT_PROVIDER=pi 1p daemon --runtime_id <runtime-uuid>
```

Two of these do not put themselves on `PATH`: `dsh` installs a Node CLI
under its own home directory (`$DSH_HOME`, `~/.dsh` by default) and `pi`
installs its launcher under `$PI_CODING_AGENT_DIR` (`~/.pi/agent` by
default). The daemon looks in those places too, so a plain install works
without a symlink.

The other CLIs the product lists (Copilot, OpenClaw, Hermes, Gemini,
Cursor Agent, Kimi, Kiro CLI, Antigravity) are not run by this daemon
yet — it has no code path for them.

### How It Works

1. On start, the daemon detects the local agent CLI and registers **one** runtime — the `--runtime_id` you passed. A daemon that finds no agent CLI still starts and registers, but with an empty capability list, so the server hands it no work
2. It polls the server for claimed tasks every **15 seconds** (`--claim_ms`); the server also pushes a `task_available` frame over the WebSocket, so a queued task is picked up right away instead of waiting for the next poll
3. When a task arrives, it creates an isolated working directory — a private git worktree of the agent's repository for a task that changes code, an empty private directory for a task that only has to answer — spawns the agent CLI, and streams results back
4. Heartbeats are sent every **30 seconds** (`--heartbeat_ms`) so the server knows the daemon is alive
5. On shutdown, that runtime is deregistered

### Configuration

The shipped Zig build exposes a small, honest set of knobs — this is the
complete list:

| Setting | Flag | Env Variable | Default |
|---------|------|--------------|---------|
| Runtime to service | — | `ONEPERSON_AGENT_PROVIDER` | auto-detected (opencode → claude → codex → dsh → pi) |
| Claim poll interval | `--claim_ms` | — | `15000` (15 s) |
| Heartbeat interval | `--heartbeat_ms` | — | `30000` (30 s) |
| Runtime id | `--runtime_id` | — | required |
| Workspace id | `--workspace_id` | — | — |
| Daemon token | `--token` | — | from the config file |
| Config file | `--path` | — | the default config path |

Anything else you may have seen in older docs — `ONEPERSON_DAEMON_POLL_INTERVAL`,
`ONEPERSON_WORKSPACES_ROOT`, `ONEPERSON_GC_*`, `ONEPERSON_*_PATH`,
`ONEPERSON_*_MODEL` — is **not read by this build**. Setting them changes
nothing.

#### Workspace garbage collection

There is none in this build. The daemon does not scan or delete task
directories on its own — a workspace directory stays on disk until you remove
it yourself.

#### Agent arguments and environment

There are no per-agent environment overrides either. What reaches the CLI
comes from the agent record on the task:

| Source | What it does |
|--------|--------------|
| The agent's `custom_args` | Appended to the CLI's command line, one argument at a time, after 1Person's own flags |
| The agent's `custom_env` | Merged into the child process's environment |

The agent's `model` field is passed as `--model` to **OpenCode and Pi only**;
Claude Code, Codex and DeepSeek Harness run on their own default model.

### Self-Hosted Server

When connecting to a self-hosted 1Person instance, the easiest approach is:

```bash
# Point the CLI at your server, authenticate, mint a daemon token
1person login --server_url https://api.example.com --email you@example.com --code 123456
1person pair --workspace_id <workspace-uuid>

# Then run the daemon
1person daemon --runtime_id <runtime-uuid>
```

The server URL is stored in `~/.config/1person/config.json`; later commands
reuse it, so only `login` needs `--server_url`.

Or point the CLI at a server explicitly:

```bash
# login stores the server URL in the config file — this build has no
# separate "set config" command
1person login --server_url https://api.example.com --email you@example.com --code 123456

# Then pair the workspace and run the daemon (foreground; Ctrl-C stops it)
1person pair --workspace_id <workspace-uuid>
1person daemon --runtime_id <runtime-uuid>
```

The config file holds `server_url`, the session `token` and the
per-workspace `daemon_tokens`. There is no `app_url` field in this build.

### Profiles

Profiles are the target design for running multiple daemons on the same machine — for example, one for production and one for a staging server.

> **Not implemented yet.** The shipped CLI has no profiles: there is no `setup` wizard, no `--profile` flag, and no profile-scoped config directory. The command lines below are the target design.

```bash
# Set up a staging profile
1person setup self-host --profile staging --server-url https://api-staging.example.com --app-url https://staging.example.com

# Start its daemon
1person daemon start --profile staging

# Default profile runs separately
1person daemon start
```

Each profile would get its own config directory (`~/.1person/profiles/<name>/`), daemon state, health port, and workspace root.

The equivalent that works today is one config file per daemon — `--path`
points every command at a different file, so the second daemon keeps its own
credentials and tokens:

```bash
# A second, fully isolated daemon: its own config, its own runtime
1person login --path ~/.config/1person/staging.json --server_url https://api-staging.example.com --email you@example.com --code 123456
1person pair --path ~/.config/1person/staging.json --workspace_id <workspace-uuid>
1person daemon --path ~/.config/1person/staging.json --runtime_id <runtime-uuid>
```

## Workspaces

### Working with multiple workspaces

The shipped CLI has **no stored "current workspace"**. Every workspace-scoped
command names the workspace explicitly:

- `--workspace_id <id>` on the command — the flag is spelled with an underscore
- `1p workspaces` lists every workspace the session can see (read-only)

The config file stores daemon tokens per workspace (`daemon_tokens`), not a
selected workspace. A daemon token is bound to one workspace, so serving a
second workspace means pairing it and running a second daemon with
`--workspace_id <id>`.

> **Not implemented yet.** The `--workspace-id` spelling (hyphen), the
> `ONEPERSON_WORKSPACE_ID` environment variable, and a profile-scoped default
> workspace are target design — this build reads none of them.

### List Workspaces

```bash
1person workspaces
```

Read-only listing: one `<id>\t<name>` line per workspace.

> **Not implemented yet.** The shipped listing takes no filters — no
> `--full-id`, no `--output json`, and no `*` marker for a "current"
> workspace. The richer listing below is the target design:

```bash
1person workspace list
1person workspace list --full-id
1person workspace list --output json
```

The current default workspace is marked with `*`. Table output shows short UUID prefixes — pass `--full-id` when you need the canonical UUIDs.

### Switch Default Workspace

There is nothing to switch: this build has no notion of a default workspace. Target the workspace per command instead:

```bash
1person pair --workspace_id <workspace-uuid>
1person daemon --runtime_id <runtime-uuid> --workspace_id <workspace-uuid>
```

`--workspace_id` on the daemon picks which stored daemon token to use; on `pair` it says which workspace the new token is bound to.

> **Not implemented yet.** The target design has a sticky default workspace —
> a `workspace switch` command that verifies access and then remembers the
> workspace for later commands, plus a `config set workspace_id` low-level
> equivalent that skips the access check. Neither exists in this build.

### Get Details

There is no per-workspace read in this build; the listing above is the whole surface.

> **Not implemented yet.** The target design has a per-workspace read:

```bash
1person workspace get <workspace-id>
1person workspace get <workspace-id> --output json
```

Passing no `<workspace-id>` would resolve to the current default workspace, so it doubles as "what workspace am I on?".

### List Members

The shipped CLI lists **agents** in a workspace, not members:

```bash
1person agents --workspace_id <workspace-uuid>
```

One `<id>\t<name>` line per agent.

> **Not implemented yet.** Listing workspace *members* is target design:

```bash
1person workspace member list <workspace-id>
```

## Issues

> **Not implemented yet.** The shipped CLI has no `issue` command. The whole
> issue surface today is a read-only listing:
>
> ```bash
> 1person issues --workspace_id <workspace-uuid>
> ```
>
> It prints one `<id>\t<title>` line per issue. Everything below describes
> the target `issue` command, whose subcommands and filters are not shipped.

### List Issues

> **Not implemented yet.** Target design — the shipped listing takes only
> `--workspace_id` and `--path`:

```bash
1person issue list
1person issue list --status in_progress
1person issue list --priority urgent --assignee "Agent Name"
1person issue list --assignee-id 5fb87ac7-23b5-4a7a-81fa-ed295a54545d
1person issue list --full-id
1person issue list --limit 20 --output json
```

Table output shows a routable issue `KEY` such as `MUL-123`; copy that key into follow-up commands like `issue get`, `issue comment list`, `issue status`, or `--parent`. Add `--full-id` when you need canonical UUIDs. Available filters: `--status`, `--priority`, `--assignee` / `--assignee-id`, `--project`, `--metadata`, `--limit`. Use `--assignee-id <uuid>` for unambiguous filtering when names overlap.

Use `--metadata key=value` (repeatable; combined with AND) to filter by per-issue metadata. The value is JSON-parsed: `true`/`false` become bool, numbers become numbers, anything else is a string. Wrap as `'"42"'` to force a string when the value would otherwise sniff as a number:

> **Not implemented yet.** Target design — the shipped `issues` listing takes
> no metadata filter:

```bash
1person issue list --metadata pipeline_status=waiting_review
1person issue list --metadata pr_number=482 --metadata is_blocked=true
```

### Get Issue

> **Not implemented yet.** Target design — the shipped CLI has no `issue get`:

```bash
1person issue get <id>
1person issue get <id> --output json
```

### Create Issue

> **Not implemented yet.** Target design — the shipped CLI cannot create issues:

```bash
1person issue create --title "Fix login bug" --description "..." --priority high --assignee "Lambda"
1person issue create --title "Fix login bug" --assignee-id 5fb87ac7-23b5-4a7a-81fa-ed295a54545d
```

Flags: `--title` (required), `--description`, `--status`, `--priority`, `--assignee` / `--assignee-id`, `--parent`, `--project`, `--due-date`. Pass `--assignee-id <uuid>` (mutually exclusive with `--assignee`) when scripting against the IDs the target member and agent listings return (`--output json`).

### Update Issue

> **Not implemented yet.** Target design — the shipped CLI cannot update issues:

```bash
1person issue update <id> --title "New title" --priority urgent
```

### Assign Issue

> **Not implemented yet.** Target design — the shipped CLI cannot assign issues:

```bash
1person issue assign <id> --to "Lambda"
1person issue assign <id> --to-id 5fb87ac7-23b5-4a7a-81fa-ed295a54545d
1person issue assign <id> --unassign
```

Pass `--to-id <uuid>` to assign by canonical UUID (mutually exclusive with `--to`); useful when names overlap across members and agents.

### Change Status

> **Not implemented yet.** Target design — the shipped CLI cannot change an
> issue's status:

```bash
1person issue status <id> in_progress
```

Valid statuses: `backlog`, `todo`, `in_progress`, `in_review`, `done`, `blocked`, `cancelled`.

### Comments

> **Not implemented yet.** Target design — the shipped CLI has no comment
> commands:

```bash
# List comments — flat timeline, chronological. Hard cap of 2000 rows; on
# long-running issues prefer one of the thread-aware reads below to keep
# context windows tight.
1person issue comment list <issue-id>

# Single thread (root + every descendant). Anchor may be the root itself
# or any reply inside the thread — the server walks up to the root.
1person issue comment list <issue-id> --thread <comment-id>

# Single thread, capped to the N most recent replies. The thread root is
# always included (even with --tail 0), so an agent landing on a long
# thread keeps the "what is this about" context without dragging hundreds
# of replies into its prompt.
1person issue comment list <issue-id> --thread <comment-id> --tail 30

# Scroll older replies inside the same thread. --before / --before-id are
# the reply cursor that the previous response emitted on stderr as
# `Next reply cursor: --before <ts> --before-id <reply-id>`.
1person issue comment list <issue-id> --thread <comment-id> --tail 30 \
    --before <ts> --before-id <reply-id>

# Most recently active threads (root + every descendant), grouped by
# thread. Returns N complete conversational arcs, oldest-active first so
# the freshest thread sits closest to "now" in an agent prompt.
1person issue comment list <issue-id> --recent 20

# Scroll older threads. Under --recent, --before / --before-id are a
# THREAD cursor (thread last_activity_at + root id), emitted on stderr as
# `Next thread cursor: --before <ts> --before-id <root-id>`.
1person issue comment list <issue-id> --recent 20 \
    --before <ts> --before-id <root-id>

# Incremental polling. Combines with --thread or --recent; filters out
# replies created on or before <ts> from the page (the thread root is
# exempt so the agent always gets context).
1person issue comment list <issue-id> --thread <comment-id> --tail 30 \
    --since <RFC3339-timestamp>

# Add a comment
1person issue comment add <issue-id> --content "Looks good, merging now"

# Reply to a specific comment
1person issue comment add <issue-id> --parent <comment-id> --content "Thanks!"

# Delete a comment
1person issue comment delete <comment-id>
```

**`--before` / `--before-id` semantics depend on the paging mode**, by
design — same flag, different scope:

| Mode | What the cursor walks | stderr label |
| --- | --- | --- |
| `--recent N` | Older *threads* (last_activity_at, root_id) | `Next thread cursor` |
| `--thread <id> --tail N` | Older *replies* inside that thread (created_at, id) | `Next reply cursor` |

Outside those two modes (`--thread` without `--tail`, or no `--thread`
and no `--recent`) the cursor flags are rejected so they cannot silently
no-op. The server emits the cursor headers (`X-1Person-Next-Before` /
`X-1Person-Next-Before-Id`) only when an older page actually exists —
exact-boundary pages (e.g. `--tail 3` on a thread with exactly 3
replies) intentionally return no cursor so callers stop paginating.

When `--since` is combined with `--recent` or `--thread --tail`, the
server additionally suppresses the cursor once the cursor target itself
is older than `since`. Older pages walk strictly older rows, so they
cannot satisfy `> since` either — emitting a cursor there would just
hand back root-only pages until the caller reaches the start of the
thread / issue. Incremental polling stops at the first page whose
cursor target falls before the watermark.

### Metadata

Per-issue metadata is a small KV map agents use to track pipeline state (PR number, pipeline status, waiting_on, ...). Keys match `^[a-zA-Z_][a-zA-Z0-9_.-]{0,63}$`, values are primitives (string / number / bool), max 50 keys per issue, blob capped at 8KB.

The bar for writing is high: pin a value only when it is materially important to the issue AND likely to be re-read by future runs on this same issue (the PR URL, the deploy URL, what we're blocked on). Most runs write zero new keys — that's the expected case. Don't pin runtime bookkeeping like `attempts`, single-run investigation notes, large logs, secrets/tokens, or description/comment copies — see the agent runtime prompt for the full anti-pattern list.

> **Not implemented yet.** Target design — the shipped CLI has no `issue metadata`
> commands:

```bash
# List every key on an issue
1person issue metadata list <issue-id>

# Read a single key
1person issue metadata get <issue-id> --key pipeline_status

# Write a single key — value auto-typed (true/false → bool, numbers → number, else string)
1person issue metadata set <issue-id> --key pipeline_status --value waiting_review
1person issue metadata set <issue-id> --key pr_number --value 482
1person issue metadata set <issue-id> --key is_blocked --value true

# Force a specific type when sniffing would pick the wrong one
1person issue metadata set <issue-id> --key code --value 42 --type string

# Remove a key
1person issue metadata delete <issue-id> --key pipeline_status
```

All writes are single-key atomic — concurrent agents writing different keys do not lose each other's updates. To query, use `1person issue list --metadata key=value` (see *List Issues* above).

### Subscribers

> **Not implemented yet.** Target design — the shipped CLI has no subscriber
> commands:

```bash
# List subscribers of an issue
1person issue subscriber list <issue-id>

# Subscribe yourself to an issue
1person issue subscriber add <issue-id>

# Subscribe another member or agent by name
1person issue subscriber add <issue-id> --user "Lambda"

# Unsubscribe yourself
1person issue subscriber remove <issue-id>

# Unsubscribe another member or agent
1person issue subscriber remove <issue-id> --user "Lambda"
```

Subscribers receive notifications about issue activity (new comments, status changes, etc.). Without `--user`, the command acts on the caller.

### Execution History

> **Not implemented yet.** Target design — the shipped CLI has no run-history
> commands:

```bash
# List all execution runs for an issue
1person issue runs <issue-id>
1person issue runs <issue-id> --full-id
1person issue runs <issue-id> --output json

# View messages for a specific execution run
1person issue run-messages <task-id>
1person issue run-messages <short-task-id> --issue <issue-id>
1person issue run-messages <task-id> --output json

# Incremental fetch (only messages after a given sequence number)
1person issue run-messages <task-id> --since 42 --output json
```

The `runs` command shows all past and current executions for an issue, including running tasks. Table output uses short task UUID prefixes by default; pass `--full-id` to print canonical task UUIDs. The `run-messages` command accepts full task UUIDs directly; copied short task prefixes must be scoped with `--issue <issue-id>` so the CLI only checks that issue's runs. It shows the detailed message log (tool calls, thinking, text, errors) for a single run. Use `--since` for efficient polling of in-progress runs.

## Projects

Projects group related issues (e.g. a sprint, an epic, a workstream). Every project
belongs to a workspace and can optionally have a lead (member or agent).

> **Not implemented yet.** The shipped CLI has no `project` command at all.
> The whole workspace surface today is `1p workspaces`, `1p agents` and
> `1p issues` — all read-only. Everything below is target design.

### List Projects

> **Not implemented yet.** Target design — the shipped CLI cannot list projects:

```bash
1person project list
1person project list --status in_progress
1person project list --output json
```

Available filters: `--status`.

### Get Project

> **Not implemented yet.** Target design — the shipped CLI cannot read a project:

```bash
1person project get <id>
1person project get <id> --output json
```

### Create Project

> **Not implemented yet.** Target design — the shipped CLI cannot create projects:

```bash
1person project create --title "2026 Week 16 Sprint" --icon "🏃" --lead "Lambda"
```

Flags: `--title` (required), `--description`, `--status`, `--icon`, `--lead`.

### Update Project

> **Not implemented yet.** Target design — the shipped CLI cannot update projects:

```bash
1person project update <id> --title "New title" --status in_progress
1person project update <id> --lead "Lambda"
```

Flags: `--title`, `--description`, `--status`, `--icon`, `--lead`.

### Change Status

> **Not implemented yet.** Target design — the shipped CLI cannot change a
> project's status:

```bash
1person project status <id> in_progress
```

Valid statuses: `planned`, `in_progress`, `paused`, `completed`, `cancelled`.

### Delete Project

> **Not implemented yet.** Target design — the shipped CLI cannot delete projects:

```bash
1person project delete <id>
```

### Associating Issues with Projects

Use the `--project` flag on `issue create` / `issue update` to attach an issue to a
project, or on `issue list` to filter issues by project:

> **Not implemented yet.** Target design — the shipped `issues` listing takes no
> `--project` filter and the CLI cannot create or update issues:

```bash
1person issue create --title "Login bug" --project <project-id>
1person issue update <issue-id> --project <project-id>
1person issue list --project <project-id>
```

## Setup

> **Not implemented yet.** The shipped CLI has no `setup` wizard. Use
> `1p login` → `1p pair` → `1p daemon` instead (see *Quick Start*). The
> command lines below are the target design.

```bash
# One-command setup for 1Person Cloud: configure, authenticate, and start the daemon
1person setup

# For local self-hosted deployments
1person setup self-host

# Custom ports
1person setup self-host --port 9090 --frontend-port 4000

# On-premise with custom domains
1person setup self-host --server-url https://api.example.com --app-url https://app.example.com
```

The wizard would configure the CLI, open your browser for authentication, and start the daemon — all in one step; `setup self-host` would connect to a self-hosted server instead of 1Person Cloud.

The equivalent that works today is three commands:

```bash
1person login --server_url https://api.example.com --email you@example.com --code 123456
1person pair --workspace_id <workspace-uuid>
1person daemon --runtime_id <runtime-uuid>
```

## Configuration

### View Config

```bash
1person config
```

Read-only: prints the resolved config file path, the server URL, whether a session token is set, and how many daemon tokens are stored. `--path` shows another config file instead of the default one.

### Set Values

This build has no writable config command — `1p config` only prints. The values are written by the commands that own them:

```bash
# server_url — written by login
1person login --server_url https://api.example.com --email you@example.com --code 123456

# daemon token — written by pair, keyed by workspace
1person pair --workspace_id <workspace-id>
```

> **Not implemented yet.** The target design adds a writable `config set` for the server URL, the app URL and a stored default workspace. The shipped config file holds `server_url`, the session `token` and the per-workspace `daemon_tokens` — nothing else.

## Autopilot Commands

Autopilots are scheduled/triggered automations that dispatch agent tasks (either by creating an issue or by running an agent directly).

> **Not implemented yet.** The shipped CLI has no `autopilot` command at all.
> Everything below is target design.

### List Autopilots

> **Not implemented yet.** Target design — the shipped CLI cannot list autopilots:

```bash
1person autopilot list
1person autopilot list --full-id
1person autopilot list --status active --output json
```

Autopilot table IDs are short UUID prefixes; follow-up autopilot commands accept copied prefixes when they are unique in the current workspace. Use `--full-id` to print canonical UUIDs.

### Get Autopilot Details

> **Not implemented yet.** Target design — the shipped CLI cannot read an autopilot:

```bash
1person autopilot get <id>
1person autopilot get <id> --output json   # includes triggers
```

### Create / Update / Delete

> **Not implemented yet.** Target design — the shipped CLI cannot manage autopilots:

```bash
1person autopilot create \
  --title "Nightly bug triage" \
  --description "Scan todo issues and prioritize." \
  --agent "Lambda" \
  --mode create_issue

1person autopilot update <id> --status paused
1person autopilot update <id> --description "New prompt"
1person autopilot delete <id>
```

`--mode` accepts `create_issue` (creates a new issue on each run and assigns it to the agent) or `run_only` (enqueues a direct agent task without creating an issue). `--agent` accepts either a name or UUID.

### Manual Trigger

> **Not implemented yet.** Target design — the shipped CLI cannot trigger an autopilot:

```bash
1person autopilot trigger <id>            # Fires the autopilot once, returns the run
```

### Run History

> **Not implemented yet.** Target design — the shipped CLI cannot read autopilot runs:

```bash
1person autopilot runs <id>
1person autopilot runs <id> --limit 50 --output json
```

### Schedule Triggers

> **Not implemented yet.** Target design — the shipped CLI cannot manage triggers:

```bash
1person autopilot trigger-add <autopilot-id> --cron "0 9 * * 1-5" --timezone "America/New_York"
1person autopilot trigger-update <autopilot-id> <trigger-id> --enabled=false
1person autopilot trigger-delete <autopilot-id> <trigger-id>
```

Only cron-based `schedule` triggers are currently exposed via the CLI. The data model also defines `webhook` and `api` kinds, but there is no server endpoint that fires them yet, so they're not surfaced here.

## Other Commands

```bash
1person version                          # Show CLI version and commit hash
1person update                           # Update to latest version
1person agents --workspace_id <ws-uuid>  # List agents in a workspace
```

## Output Formats

The target command set supports `--output` with two formats:

- `table` — human-readable table (default for list commands)
- `json` — structured JSON (useful for scripting and automation)

> **Not implemented yet.** The shipped CLI has no `--output` flag: the
> listings print plain `<id>\t<name>` lines and `1p version` prints one line.
> The examples below are target design.

```bash
1person issue list --output json
1person daemon status --output json
```

## Error Messages

The shipped Zig CLI keeps its error output plain:

| Situation | What it prints |
| --- | --- |
| Unknown command or flag | `error: UnknownFlag`, `error: TooManyPositionalArgs` |
| Missing required flag | `error: --runtime_id is required`, `error: --workspace_id is required`, `error: --agent_id is required` |
| No session yet | `not logged in — run "1p login" first (config: <path>)` |
| Daemon without a token | `no daemon token stored — run "1p pair" first` |
| Server rejected the request | `workspaces failed (HTTP 404): <server error>` |

A bad command line or a missing required flag exits `1`.

### Target design (the retired Go CLI)

> **Not implemented yet.** This subsection describes the retired Go CLI's
> error-translation layer (`server/internal/cli/errors.go` — that tree no
> longer exists). The shipped Zig CLI has no `--debug` flag, no exit-code
> tiers beyond `1`, no `ONEPERSON_HTTP_TIMEOUT` override and no locale switch.

The CLI funnels command errors returned to the top-level handler through a
single user-facing translation layer (`server/internal/cli/errors.go`) so that
what you see on the terminal is a short, actionable sentence rather than a raw
Go error, an HTTP status line, or an internal `resolve issue: ...` chain. (A
few commands print their own output or run deliberate fast probes — for example
`setup`'s short `/health` reachability check — and don't go through this
layer.) The underlying detail is still available on demand (see `--debug`).

#### What you see

- **Friendly, single-line message.** Transport failures (timeout, DNS,
  connection refused, TLS) and HTTP status failures (401/403/404/409/400·422/
  429/5xx) are each rendered as one clear sentence with a next step — for
  example a timeout suggests checking the network or raising
  `ONEPERSON_HTTP_TIMEOUT`, and a 401 tells you to run `1person login`.
- **Server-provided validation messages are preserved.** For a 400/422 that
  carries a message from the server, that message is shown verbatim
  (`Invalid request: <server message>`); only when there is none do you get the
  generic "check your values / run with --help" hint.
- **No leaked internals by default.** Raw URLs, status lines, JSON bodies, and
  the internal verb chain are hidden unless you ask for them.

#### Language

Messages default to **English**, matching the rest of the CLI's help output.
If a Chinese locale is detected in `LC_ALL`, `LC_MESSAGES`, or `LANG` (in that
precedence order), messages switch to **Chinese**. No flag is needed; set the
locale as usual:

> **Not implemented yet.** Target design — the shipped CLI prints English only:

```bash
LANG=zh_CN.UTF-8 1person issue get MUL-9999   # 错误信息显示为中文
```

#### Exit codes

The process exit code is tiered so scripts can branch on the failure class:

| Exit code | Meaning |
| --- | --- |
| `0` | success |
| `1` | generic / unclassified error |
| `2` | network error (timeout, DNS, connection refused, TLS, offline) |
| `3` | authentication / authorization (HTTP 401, 403) |
| `4` | not found (HTTP 404) |
| `5` | validation (HTTP 400, 422) |

> **Not implemented yet.** Target design — the shipped CLI exits `1` for any
> failure:

```bash
1person issue get MUL-9999
if [ $? -eq 4 ]; then echo "no such issue"; fi
```

#### Seeing the full detail (`--debug`)

Pass the global `--debug` flag (or set `ONEPERSON_DEBUG=1`) to print the complete
original error chain — the internal verb chain, the request method/path/status,
and the raw server body — underneath the friendly message. Use it when you need
to file a bug or understand exactly what the server returned:

> **Not implemented yet.** Target design — the shipped CLI has neither flag:

```bash
1person issue list --debug
ONEPERSON_DEBUG=1 1person issue update MUL-1234 --title "x"
```

#### Request timeout

API requests use a default timeout of 30 seconds. Override it with
`ONEPERSON_HTTP_TIMEOUT` when you are on a slow network; it accepts a Go duration
(`45s`, `2m`) or a plain number of seconds (`45`). Command-level deadlines are
always at least this value, so raising it takes effect across all commands.

> **Not implemented yet.** Target design — the shipped CLI reads no timeout
> environment variable:

```bash
ONEPERSON_HTTP_TIMEOUT=60s 1person issue list
```
