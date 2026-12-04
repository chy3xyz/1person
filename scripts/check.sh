#!/usr/bin/env bash
set -euo pipefail

# ==========================================================================
# Full verification pipeline: typecheck → unit tests → zserver tests → E2E
# Usage: bash scripts/check.sh
# ==========================================================================

ENV_FILE="${ENV_FILE:-.env}"
FRONTEND_DIR="${FRONTEND_DIR:-frontend}"
BACKEND_DIR="${BACKEND_DIR:-backend/zserver}"
if [ ! -f "$ENV_FILE" ]; then
  echo "Missing env file: $ENV_FILE"
  echo "Create .env from .env.example, or run 'make worktree-env' and use .env.worktree."
  exit 1
fi

set -a
# shellcheck disable=SC1090
. "$ENV_FILE"
set +a

# shellcheck disable=SC1091
. scripts/local-env.sh

# shellcheck disable=SC1091
. "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/stop-tree.sh"

BACKEND_PID=""
FRONTEND_PID=""
STARTED_BACKEND=false
STARTED_FRONTEND=false
EXIT_CODE=0

# --------------------------------------------------------------------------
# Cleanup: kill only services this script started
# --------------------------------------------------------------------------
cleanup() {
  # The status the script is exiting with. With `set -e`, an unguarded
  # command failure aborts the run with that command's status, and this trap
  # must not replace it with EXIT_CODE — which is still 0 at that point.
  # Exiting with EXIT_CODE instead made a failed run print "All checks
  # passed" and exit 0, which is how a broken PostgreSQL preflight came
  # through as a green `make check`.
  local status=$?
  echo ""
  # Stop the whole process tree, not just the direct child: `pnpm run
  # dev:web` ignores SIGTERM in some setups and leaves `next dev` running,
  # which made the old `kill` + `wait` hang here forever and left port
  # 3000 occupied for the next run.
  if [ "$STARTED_BACKEND" = true ] && [ -n "$BACKEND_PID" ]; then
    stop_tree "$BACKEND_PID" 10
    echo "    Stopped backend (PID $BACKEND_PID)"
  fi
  if [ "$STARTED_FRONTEND" = true ] && [ -n "$FRONTEND_PID" ]; then
    stop_tree "$FRONTEND_PID" 10
    echo "    Stopped frontend (PID $FRONTEND_PID)"
  fi
  echo ""
  if [ "$status" -ne 0 ]; then
    echo "✗ Checks FAILED."
    exit "$status"
  fi
  if [ "$EXIT_CODE" -ne 0 ]; then
    echo "✗ Checks FAILED."
    exit "$EXIT_CODE"
  fi
  echo "✓ All checks passed."
  exit 0
}
trap cleanup EXIT

# --------------------------------------------------------------------------
# Utility: wait until a port responds
# --------------------------------------------------------------------------
wait_for_port() {
  local port=$1 name=$2 max_wait=${3:-60} path=${4:-/}
  local elapsed=0
  echo "    Waiting for $name on :$port..."
  while ! curl -sf "http://localhost:${port}${path}" > /dev/null 2>&1; do
    sleep 1
    elapsed=$((elapsed + 1))
    if [ "$elapsed" -ge "$max_wait" ]; then
      echo "    ERROR: $name did not start within ${max_wait}s"
      EXIT_CODE=1
      exit 1
    fi
  done
  echo "    $name ready (${elapsed}s)"
}

# --------------------------------------------------------------------------
# Step 0: Ensure DB
# --------------------------------------------------------------------------
echo "==> Using env file: $ENV_FILE"
echo "==> Checking PostgreSQL..."
bash scripts/ensure-postgres.sh "$ENV_FILE"

# --------------------------------------------------------------------------
# Step 1: TypeScript typecheck
# --------------------------------------------------------------------------
echo ""
echo "==> [1/5] TypeScript typecheck..."
pnpm --dir "$FRONTEND_DIR" typecheck || { EXIT_CODE=1; exit 1; }

# --------------------------------------------------------------------------
# Step 2: TypeScript unit tests (Vitest)
# --------------------------------------------------------------------------
echo ""
echo "==> [2/5] TypeScript unit tests..."
pnpm --dir "$FRONTEND_DIR" test || { EXIT_CODE=1; exit 1; }

# --------------------------------------------------------------------------
# Step 3: zserver (Zig) tests
# --------------------------------------------------------------------------
echo ""
echo "==> [3/5] zserver Zig tests..."
echo "==> Running database migrations..."
(cd "$BACKEND_DIR" && zig build && ./zig-out/bin/zserver migrate) || { EXIT_CODE=1; exit 1; }
(cd "$BACKEND_DIR" && zig build test) || { EXIT_CODE=1; exit 1; }
# The documented CLI commands have to match the shipped command tree. The
# docs drifted away from it several times, and every drifted command fails
# at runtime with UnknownCommand or TooManyPositionalArgs.
bash "$BACKEND_DIR/scripts/check_cli_docs.sh" || { EXIT_CODE=1; exit 1; }
# The product UI has to use the installed binary name (`1person`). `1p` is
# what a build from source produces, so a `1p …` in the interface is a
# command the shell cannot run.
bash "$BACKEND_DIR/scripts/check_cli_ui.sh" || { EXIT_CODE=1; exit 1; }

# --------------------------------------------------------------------------
# Step 4: Start services for E2E (only if not already running)
# --------------------------------------------------------------------------
echo ""
echo "==> [4/5] Starting services for E2E..."

if curl -sf "http://localhost:${PORT}/health" > /dev/null 2>&1; then
  echo "    Backend already running on :$PORT"
else
  echo "    Starting backend..."
  # The E2E suite signs in several accounts in a short burst. The shipped
  # per-IP auth rate limit (5 send-code per minute) rejects that, so this
  # throwaway backend — which serves the test run only — gets a relaxed
  # budget. The product default is untouched.
  (cd "$BACKEND_DIR" && RATE_LIMIT_AUTH=200 RATE_LIMIT_AUTH_VERIFY=200 ./zig-out/bin/zserver server) > /tmp/1person-check-backend.log 2>&1 &
  BACKEND_PID=$!
  STARTED_BACKEND=true
  wait_for_port "$PORT" "Backend" 90 "/health"
fi

if curl -sf "http://localhost:${FRONTEND_PORT}" > /dev/null 2>&1; then
  echo "    Frontend already running on :$FRONTEND_PORT"
else
  echo "    Starting frontend..."
  pnpm --dir "$FRONTEND_DIR" run dev:web > /tmp/1person-check-frontend.log 2>&1 &
  FRONTEND_PID=$!
  STARTED_FRONTEND=true
  wait_for_port "$FRONTEND_PORT" "Frontend" 120 "/"
fi

# --------------------------------------------------------------------------
# Step 5: E2E tests (Playwright)
# --------------------------------------------------------------------------
echo ""
echo "==> [5/5] E2E tests (Playwright)..."
pnpm --dir "$FRONTEND_DIR" exec playwright test || { EXIT_CODE=1; exit 1; }
