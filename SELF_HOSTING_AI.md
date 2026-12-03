# Self-Hosting Setup (for AI Agents)

This document is designed for AI agents to execute. Follow these steps exactly to deploy a local 1Person instance and connect to it.

## Prerequisites

- Docker and Docker Compose installed
- Homebrew installed (for CLI)
- At least one AI agent CLI on PATH: `opencode`, `claude`, `codex`, `dsh`, or `pi`

> The daemon auto-detects the agent CLI in this fixed order — `opencode` → `claude` → `codex` → `dsh` → `pi` — and uses the first one it finds. Set `ONEPERSON_AGENT_PROVIDER` to pin one specific CLI. If no agent CLI is detected, the daemon registers with no capabilities and the server will not assign it any work.

## Install

```bash
# Install CLI + provision self-host server
curl -fsSL https://raw.githubusercontent.com/chy3xyz/1person/main/scripts/install.sh | bash -s -- --with-server
```

Wait for the server output `✓ 1Person server is running and CLI is ready!` before continuing.

**Expected result:**
- Frontend at http://localhost:3000
- Backend at http://localhost:8080
- `1person` CLI installed

> The install script and the Homebrew formula install the binary as `1person`. A build from source produces `backend/zserver/zig-out/bin/1p` — the same program with the same commands, so the two names are interchangeable.

## Connect the CLI

The CLI needs these commands, and they must run in this order. Do not skip ahead — `pair` requires an existing session, and `daemon` requires a minted token.

```bash
# 1. Log in with an email verification code
1person login --server_url http://localhost:8080
```

`1person login` prompts for the email address, then for the verification code. The code is emailed to that address when `RESEND_API_KEY` is configured; otherwise the backend generates it and prints it in its logs. If the code is not delivered, read it from the backend container logs:

```bash
docker compose -f docker-compose.selfhost.yml logs backend | grep "login code for"
```

> **Human input required:** the email address and the verification code must come from the user. Do not guess them. If `RESEND_API_KEY` is unset and the backend log line is unavailable, ask the user for the code.

```bash
# 2. List workspaces (prints "<uuid>\t<name>" per workspace)
1person workspaces

# 3. Mint a workspace-bound daemon token for that workspace
1person pair --workspace_id <workspace-uuid>

# 4. Start the daemon worker loop
1person daemon --runtime_id <runtime-uuid>
```

> **Human input required:** `<workspace-uuid>` must be one of the UUIDs printed by `1person workspaces` — ask the user which workspace to serve if more than one is listed. `<runtime-uuid>` is any UUID you choose (e.g. `uuidgen`); the daemon registers that runtime on the server on first contact, and the same UUID identifies it in the web UI under **Settings → Runtimes**.

`1person daemon` runs in the **foreground** and does not return on its own. Keep it running in its own terminal, or background it yourself (e.g. `1person daemon --runtime_id <uuid> &`). It logs to stdout — there is no log file and no PID file.

## Alternative: Manual Setup

```bash
git clone https://github.com/chy3xyz/1person.git
cd 1person
make selfhost
brew install chy3xyz/tap/1person
```

Then continue with the **Connect the CLI** steps above.

## Verification

There is no `daemon status` command. Verify the daemon from its own output and from the web UI:

- The daemon terminal prints `daemon registered: daemon_id=... runtime_id=...`
- The web UI lists the machine under **Settings → Runtimes**
- `1person config` reports the resolved config path, the stored server URL, and how many daemon tokens are stored:

  ```bash
  1person config
  ```

  Expected shape:

  ```text
  config: /Users/<you>/.config/1person/config.json
  server_url: http://localhost:8080
  token: (set)
  daemon_tokens: 1
  ```

## Stopping

```bash
# Stop the daemon: press Ctrl-C in the terminal that runs it
# Stop all Docker services
cd 1person
make selfhost-stop
```

## Custom Ports

If the default ports (8080/3000) are in use:

1. Edit `.env` and change `PORT` and `FRONTEND_PORT`
2. Run `make selfhost`
3. Log in against the matching server URL — the CLI takes the port in `--server_url`, it has no port flags:

   ```bash
   1person login --server_url http://localhost:<PORT>
   1person pair --workspace_id <workspace-uuid>
   1person daemon --runtime_id <runtime-uuid>
   ```

## Troubleshooting

- **Backend not ready:** `docker compose -f docker-compose.selfhost.yml logs backend`
- **Frontend not ready:** `docker compose -f docker-compose.selfhost.yml logs frontend`
- **Daemon issues:** read the daemon's own stdout — it runs in the foreground and prints errors there. There is no `daemon logs` command.
- **`not logged in — run "1p login" first`:** `1person pair` was run before `1person login`. Log in first.
- **`no daemon token stored — run "1p pair" first`:** `1person daemon` was run before `1person pair`. Mint the token first.
- **`--runtime_id is required`:** pass `--runtime_id <uuid>` to `1person daemon`.
- **Health checks:** `curl http://localhost:8080/health` for liveness, `curl http://localhost:8080/readyz` for dependency-aware readiness
