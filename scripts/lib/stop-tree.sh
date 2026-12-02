#!/usr/bin/env bash
# Stop a process together with every process it spawned.
#
# Sourced by scripts/check.sh (and testable on its own).
#
# Why this exists: the verification script starts `pnpm run dev:web` and
# stopped it with a bare `kill <pid>`. pnpm does not reliably forward
# SIGTERM to the `next dev` it spawned, so the whole tree survived the
# signal and the following `wait` blocked forever — `make check` hung in
# cleanup and never returned. The orphaned `next dev` also kept holding
# port 3000, so the next run silently reused a stale frontend.

# Print every descendant of $1, children before parents.
stop_tree_descendants() {
  local pid=$1 child
  for child in $(pgrep -P "$pid" 2>/dev/null || true); do
    stop_tree_descendants "$child"
    printf '%s\n' "$child"
  done
}

# True when $1 is a running process. An exited-but-unreaped zombie counts
# as gone — it is only waiting to be reaped by `wait`.
stop_tree_alive() {
  local pid=$1 stat
  [ -n "$pid" ] || return 1
  stat="$(ps -o stat= -p "$pid" 2>/dev/null | tr -d ' ')"
  [ -n "$stat" ] || return 1
  case "$stat" in
    Z*) return 1 ;;
    *) return 0 ;;
  esac
}

# stop_tree <pid> [grace_seconds]
#
# Sends SIGTERM to the whole tree, waits up to grace_seconds for the
# direct child to exit, then escalates to SIGKILL. Always returns; never
# blocks indefinitely.
stop_tree() {
  local pid=${1:-} grace=${2:-10}
  [ -n "$pid" ] || return 0
  stop_tree_alive "$pid" || return 0

  local -a tree=()
  local line
  while IFS= read -r line; do
    [ -n "$line" ] && tree+=("$line")
  done < <(stop_tree_descendants "$pid")

  # Children first: a parent that exits first can orphan or respawn the
  # child it was supposed to own.
  if [ ${#tree[@]} -gt 0 ]; then
    kill -TERM "${tree[@]}" 2>/dev/null || true
  fi
  kill -TERM "$pid" 2>/dev/null || true

  local waited=0
  while stop_tree_alive "$pid" && [ "$waited" -lt "$grace" ]; do
    sleep 1
    waited=$((waited + 1))
  done

  if stop_tree_alive "$pid"; then
    # SIGTERM was ignored — escalate.
    if [ ${#tree[@]} -gt 0 ]; then
      kill -KILL "${tree[@]}" 2>/dev/null || true
    fi
    kill -KILL "$pid" 2>/dev/null || true
    waited=0
    while stop_tree_alive "$pid" && [ "$waited" -lt 5 ]; do
      sleep 1
      waited=$((waited + 1))
    done
  fi

  wait "$pid" 2>/dev/null || true
  return 0
}
