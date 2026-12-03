# 1Person CLI — Installation Guide for AI Agents

> **Audience:** This document is designed for AI agents (Claude Code, Codex, etc.) to read and execute step-by-step. Each step includes the exact shell commands to run, expected outcomes, and error handling.

## One-Line Instruction for Users

Give this instruction to your AI agent:

```
Fetch https://github.com/chy3xyz/1person/blob/main/CLI_INSTALL.md and follow the instructions to install 1Person CLI, log in, pair a workspace, and start the daemon on this machine.
```

> **What the CLI actually is.** `1person` has exactly ten flat commands —
> `config`, `login`, `pair`, `daemon`, `workspaces`, `agents`, `agent`,
> `issues`, `update`, `version`. There is no setup wizard, no `auth`
> subcommand, no daemon lifecycle subcommands, and no writable config
> command (`config` only prints what is resolved). The daemon runs in the
> **foreground**: Ctrl-C stops it, and it writes neither a PID file nor a
> log file.
>
> The install script installs the binary as `1person`; a source build
> produces the same program under the name `1p`
> (`backend/zserver/zig-out/bin/1p`). The program prints itself as `1p`
> either way, so `1person version` prints `1p <version> (commit: …)`.

---

## Step 1: Check if 1Person CLI is already installed

Run:

```bash
1person version
```

- **If it prints a version string** (e.g. `1p v0.x.x (commit: 1a2b3c4)`): skip to **Step 3**.
- **If command not found**: continue to **Step 2**.

---

## Step 2: Install the 1Person CLI

> **Windows users:** Skip to [Option C: Windows (PowerShell)](#option-c-windows-powershell) below.

### Option A: Homebrew (preferred — macOS/Linux)

Check if Homebrew is available:

```bash
which brew
```

If `brew` is found, install via Homebrew:

```bash
brew install chy3xyz/tap/1person
```

> **Not available yet.** The `chy3xyz/tap` Homebrew tap is not published, so
> this command fails today. Use [Option D: Build from source](#option-d-build-from-source-works-today)
> until the tap ships.

Then verify:

```bash
1person version
```

If the version prints successfully, skip to **Step 3**.

To upgrade later, run:

```bash
brew upgrade chy3xyz/tap/1person
```

### Option B: Download from GitHub Releases (macOS/Linux, no Homebrew)

If Homebrew is not available, download the binary directly (same asset names as `scripts/install.sh`):

```bash
# Resolve platform triple used by Zig CLI releases
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64)  OS_ARCH="aarch64-macos" ;;
  Darwin-x86_64) OS_ARCH="x86_64-macos" ;;
  Linux-x86_64)  OS_ARCH="x86_64-linux" ;;
  Linux-aarch64) OS_ARCH="aarch64-linux" ;;
  *) echo "Unsupported platform"; exit 1 ;;
esac

BASE="https://github.com/chy3xyz/1person/releases/latest/download"
curl -fsSL "$BASE/1person-${OS_ARCH}" -o /tmp/1person
chmod +x /tmp/1person
sudo mv /tmp/1person /usr/local/bin/1person
```

> **Not available yet.** No CLI release has been published, so the download
> URL returns 404. The asset names above are the contract that `1person
> update` and `scripts/install.sh` use, so they are the right names to
> publish under. Meanwhile use [Option D](#option-d-build-from-source-works-today).

Verify:

```bash
1person version
```

**If this fails:**
- Check that `/usr/local/bin` is in `$PATH`.
- On Linux, you may need `chmod +x /usr/local/bin/1person`.
- If `sudo` is not available, install to a user-writable directory: `mv /tmp/1person ~/.local/bin/1person` and ensure `~/.local/bin` is in `$PATH`.

### Option C: Windows (PowerShell)

Run in PowerShell (no admin required):

```powershell
irm https://raw.githubusercontent.com/chy3xyz/1person/main/scripts/install.ps1 | iex
```

This downloads the latest Windows binary from GitHub Releases, installs it to `%USERPROFILE%\.1person\bin\`, and adds it to your user PATH.

> **Not available yet.** The installer pulls the same release assets as
> Option B, so it has nothing to download until a release is published.

Verify:

```powershell
1person version
```

**If this fails:**
- Restart your terminal so the updated PATH takes effect.
- If you use Scoop, the installer will use it automatically: `scoop bucket add 1person https://github.com/chy3xyz/scoop-bucket.git && scoop install 1person`
- If your execution policy blocks the script: `Set-ExecutionPolicy -Scope CurrentUser -ExecutionPolicy RemoteSigned` then re-run.

### Option D: Build from source (works today)

```bash
git clone https://github.com/chy3xyz/1person.git
cd 1person
make build
mkdir -p ~/.local/bin
install -m 0755 backend/zserver/zig-out/bin/1p ~/.local/bin/1person
```

`make build` produces the CLI as `1p`; the last line installs that same
program under the name `1person`. Make sure `~/.local/bin` is in `$PATH`,
then run `1person version`.

---

## Step 3: Log in

Run:

```bash
1person login --server_url http://localhost:8080 --email you@example.com --code 123456
```

- `--server_url` defaults to `http://localhost:8080`. `--email` and `--code` are prompted for when omitted, so plain `1person login` works interactively.
- This is an **email verification-code** login, not a browser flow. The CLI asks the server to send a code to your address, exchanges it for a session token, and stores that token in `~/.config/1person/config.json` (mode 0600). No browser window opens.

Verify:

```bash
1person config
```

Expected output:

```
config: /Users/you/.config/1person/config.json
server_url: http://localhost:8080
token: (set)
daemon_tokens: 0
```

**If login fails:**
- If no verification code arrives: the server mails the code. A self-hosted server without `RESEND_API_KEY` configured prints the code in its backend log instead — read it there and re-run with `--code`.
- If the server URL needs to be customized: pass `--server_url <url>` to `1person login`. There is no separate "set config" command — the login command is what stores the server URL.
- If the code was wrong: request a new one and run `1person login` again.

---

## Step 4: Pair a workspace and start the daemon

The daemon authenticates with a **workspace-bound** token (`1d_…`), not with your session token. Mint that token first.

### 4a. Find the workspace id

```bash
1person workspaces
```

Prints one `<id>\t<name>` line per workspace your session can see. Copy the id of the workspace the daemon should serve.

### 4b. Mint the workspace-bound daemon token

```bash
1person pair --workspace_id <workspace-uuid>
```

This requires a completed **Step 3** (the CLI reports `not logged in — run "1p login" first` otherwise). The token is stored in the config file under `daemon_tokens`, keyed by workspace id.

### 4c. Run the daemon

```bash
1person daemon --runtime_id <runtime-uuid>
```

- `--runtime_id` is **required** and is yours to choose: any UUID works. The daemon registers exactly that one runtime (the server has no "create runtime" API — the daemon registers itself).
- The daemon runs in the **foreground**. Ctrl-C (SIGINT) stops it and deregisters it. It listens on no port and writes no log file — everything goes to stdout.
- It sends a heartbeat every 30 s (`--heartbeat_ms`) and polls for tasks every 15 s (`--claim_ms`).
- If you paired more than one workspace, add `--workspace_id <id>` to pick the token.
- To serve a second workspace or a second agent CLI, start a **second** daemon with a different `--runtime_id` (and `ONEPERSON_AGENT_PROVIDER` for the second tool). One daemon registers one runtime, and a daemon token is bound to one workspace.

Expected output on stdout:

```
agent provider detected: claude
daemon registered: daemon_id=… runtime_id=…
daemon websocket connected
```

**If the daemon does not start:**
- `no server_url configured — run "1p login" first`: finish **Step 3**.
- `no daemon token stored — run "1p pair" first` (or `no daemon token for workspace <id>`): run **4b**.
- `error: --runtime_id is required`: pass `--runtime_id <uuid>`.

---

## Step 5: Verify everything is working

1. `1person config` shows `token: (set)` and `daemon_tokens: 1` (or more, if you paired several workspaces).
2. The daemon's stdout shows `daemon registered: …` and `daemon websocket connected`.
3. The daemon's stdout shows `agent provider detected: <cli>` — one of `opencode`, `claude`, `codex`, `dsh`, `pi`. Those five are the only CLIs the daemon can drive; the first one that runs wins, in that order.
4. The runtime shows as online in the 1Person console — the server records the daemon's heartbeat.

If step 3 is missing, the daemon found no supported agent CLI. It still starts and registers normally, but with an empty capability list, so the server hands it no work. Install one of the five CLIs above (or point `ONEPERSON_AGENT_PROVIDER` at the one you already have) and restart the daemon — detection happens at start-up, so Ctrl-C and run the command again:

> "The 1Person daemon is running but no AI agent CLI was detected. It registered with no capabilities, so the server will not assign it any task. Please install one of `opencode`, `claude`, `codex`, `dsh`, `pi` (or set `ONEPERSON_AGENT_PROVIDER`), then restart the daemon."

---

## Summary

When all steps are complete, inform the user:

> "1Person CLI is installed, you are logged in, and the daemon is running in the foreground. Agents in the workspace you paired can now execute tasks on this machine. Use `1person workspaces` to list workspaces, `1person agents --workspace_id <id>` to list agents, `1person issues --workspace_id <id>` to list issues, and `1person config` to check the stored credentials. The daemon writes no log file — its output goes to stdout, so redirect it yourself if you run the daemon detached."
