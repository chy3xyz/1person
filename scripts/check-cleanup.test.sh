#!/usr/bin/env bash
set -uo pipefail

# Regression test: the verification script must be able to stop the
# services it started.
#
# `scripts/check.sh` used to stop them with a bare `kill <pid>` followed by
# `wait <pid>`. `pnpm run dev:web` does not reliably forward SIGTERM to the
# `next dev` it spawned, so the process tree survived the signal and the
# `wait` blocked forever: `make check` hung in cleanup and never returned.
# The orphaned `next dev` also kept port 3000 occupied, so the following
# run reused a stale frontend instead of starting its own.
#
# The test builds a throwaway process tree that ignores SIGTERM (like pnpm
# plus next dev) and checks three things:
#   1. the old pattern — a bare kill — really does fail to stop it,
#   2. `stop_tree` stops the whole tree within a bounded time,
#   3. `scripts/check.sh` actually uses `stop_tree`.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

# shellcheck disable=SC1091
. "$ROOT_DIR/scripts/lib/stop-tree.sh"

if ! grep -q 'stop_tree_descendants()' "$ROOT_DIR/scripts/lib/stop-tree.sh"; then
  echo "FAIL: scripts/lib/stop-tree.sh is missing or incomplete"
  exit 1
fi

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/1person-check-cleanup.XXXXXX")"
child_pid_file="$tmp_dir/child.pid"

cleanup_tmp() {
  if [ -f "$child_pid_file" ]; then
    kill -KILL "$(cat "$child_pid_file")" 2>/dev/null || true
  fi
  rm -rf "$tmp_dir"
}
trap cleanup_tmp EXIT

cat > "$tmp_dir/fake-pnpm.sh" <<'STUB'
#!/usr/bin/env bash
# Behaves like `pnpm run dev:web`: ignores SIGTERM itself and leaves a
# child process (`next dev`) running.
trap '' TERM
sh -c 'trap "" TERM; while true; do sleep 1; done' &
echo "$!" > "$CHILD_PID_FILE"
while true; do sleep 1; done
STUB
chmod +x "$tmp_dir/fake-pnpm.sh"

export CHILD_PID_FILE="$child_pid_file"

# --- 1. the old pattern is not enough ---------------------------------------
"$tmp_dir/fake-pnpm.sh" &
parent_pid=$!

# Wait for the child to announce itself.
for _ in 1 2 3 4 5 6 7 8 9 10; do
  [ -s "$child_pid_file" ] && break
  sleep 1
done
if [ ! -s "$child_pid_file" ]; then
  echo "FAIL: could not start the throwaway process tree"
  exit 1
fi
child_pid="$(cat "$child_pid_file")"

kill -TERM "$parent_pid" 2>/dev/null || true
sleep 3
if ! stop_tree_alive "$parent_pid"; then
  echo "FAIL: the throwaway process died on SIGTERM — the test no longer"
  echo "      reproduces the pnpm/next-dev behaviour it is meant to cover"
  exit 1
fi
echo "ok: a bare kill leaves a SIGTERM-ignoring process running (as with pnpm)"

# --- 2. stop_tree stops the whole tree, in bounded time ---------------------
started_at=$(date +%s)
stop_tree "$parent_pid" 3
elapsed=$(( $(date +%s) - started_at ))

if stop_tree_alive "$parent_pid"; then
  echo "FAIL: stop_tree left the parent process running"
  exit 1
fi
if stop_tree_alive "$child_pid"; then
  echo "FAIL: stop_tree left the descendant process running"
  exit 1
fi
if [ "$elapsed" -gt 20 ]; then
  echo "FAIL: stop_tree took ${elapsed}s — it must not block indefinitely"
  exit 1
fi
echo "ok: stop_tree stopped the whole tree in ${elapsed}s"

# --- 3. check.sh is wired to it --------------------------------------------
if ! grep -q 'stop_tree' scripts/check.sh; then
  echo "FAIL: scripts/check.sh does not use stop_tree"
  exit 1
fi
if grep -q 'kill "\$BACKEND_PID" 2>/dev/null && wait' scripts/check.sh; then
  echo "FAIL: scripts/check.sh still uses the bare kill + wait pattern"
  exit 1
fi
echo "ok: scripts/check.sh stops services with stop_tree"

echo "check.sh cleanup ok"
