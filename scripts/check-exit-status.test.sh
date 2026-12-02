#!/usr/bin/env bash
set -uo pipefail

# Regression test: `scripts/check.sh` must report a failed run as failed.
#
# Its EXIT trap used to exit with EXIT_CODE, which is still 0 when `set -e`
# aborts the run on an unguarded command failure — the PostgreSQL preflight
# is the first one, and it is not guarded. A failed run therefore printed
# "✓ All checks passed." and exited 0, so a broken database preflight came
# through as a green `make check`. CI never caught it because CI runs the
# individual steps itself and never calls check.sh.
#
# The failure is made deterministic by shadowing `docker` with a stub that
# fails: the preflight then fails on every machine, right after the trap is
# installed, without touching a real database or container.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT_DIR"

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/1person-check-exit-status.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT

mkdir -p "$tmp_dir/bin"

cat > "$tmp_dir/bin/docker" <<'STUB'
#!/usr/bin/env bash
echo "docker stub: failing on purpose" >&2
exit 1
STUB
chmod +x "$tmp_dir/bin/docker"

cat > "$tmp_dir/env" <<ENV
POSTGRES_DB=1person
POSTGRES_USER=1person
POSTGRES_PASSWORD=1person
POSTGRES_PORT=5432
DATABASE_URL=postgres://1person:1person@localhost:5432/1person?sslmode=disable
ENV

output="$(PATH="$tmp_dir/bin:$PATH" ENV_FILE="$tmp_dir/env" bash scripts/check.sh 2>&1)"
status=$?

echo "--- check.sh output ---"
echo "$output"
echo "--- exit status: $status ---"

failed=0

if [ "$status" -eq 0 ]; then
  echo "FAIL: check.sh exited 0 although a step failed"
  failed=1
fi

if grep -q "All checks passed" <<<"$output"; then
  echo "FAIL: check.sh reported success although a step failed"
  failed=1
fi

if ! grep -q "Checks FAILED" <<<"$output"; then
  echo "FAIL: check.sh did not report the failure"
  failed=1
fi

if [ "$failed" -ne 0 ]; then
  exit 1
fi

echo "check.sh exit status ok"
