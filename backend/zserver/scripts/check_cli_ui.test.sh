#!/usr/bin/env bash
# Tests for check_cli_ui.sh — the guard that keeps the product UI from
# telling a user to run a `1p` command.
#
# A guard nobody tests is a guard that quietly stops guarding, so each rule
# gets a case that must fail and a case that must pass.
#
# Usage: bash scripts/check_cli_ui.test.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${script_dir}/check_cli_ui.sh"

if [[ ! -f "${checker}" ]]; then
  echo "check-cli-ui.test: cannot find ${checker}" >&2
  exit 1
fi

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT

failures=0

# expect <expected exit code> <name> <file body>
expect() {
  local expected="$1" name="$2" body="$3" file actual
  file="${work_dir}/case.tsx"
  printf '%s\n' "${body}" > "${file}"
  actual=0
  bash "${checker}" --file "${file}" > "${work_dir}/out.txt" 2>&1 || actual=$?
  if [[ "${actual}" -eq "${expected}" ]]; then
    printf '  ok   %s\n' "${name}"
  else
    printf '  FAIL %s (expected exit %s, got %s)\n' "${name}" "${expected}" "${actual}"
    sed 's/^/       /' "${work_dir}/out.txt"
    failures=$((failures + 1))
  fi
}

echo "check-cli-ui.test: a 1p command in the UI must fail"

expect 1 'login' 'const cmd = "1p login --email you@example.com";'
expect 1 'pair' 'const cmd = "1p pair --workspace_id abc";'
expect 1 'daemon' 'const cmd = "1p daemon --runtime_id abc";'
expect 1 'workspaces' 'const cmd = "1p workspaces";'
expect 1 'version' 'const cmd = "1p version";'
expect 1 'bare command without flags' 'const cmd = "1p config";'

echo "check-cli-ui.test: the installer name must pass"

expect 0 'login with the installed name' 'const cmd = "1person login --email you@example.com";'
expect 0 'pair with the installed name' 'const cmd = "1person pair --workspace_id abc";'
expect 0 'daemon with the installed name' 'const cmd = "1person daemon --runtime_id abc";'

echo "check-cli-ui.test: text that is not a command must pass"

expect 0 'the binary name on its own' 'const note = "A build from source produces 1p.";'
expect 0 'the source build path' 'const path = "backend/zserver/zig-out/bin/1p";'
expect 0 'a CSS length' 'const width = "1px solid red";'
expect 0 'a version string' 'const version = "1p v0.3.0 (commit: 1a2b3c4)";'
expect 0 'a word that only looks like a command' 'const note = "1p placeholder";'
expect 0 'the name inside a longer path' 'const path = "/usr/local/bin/1person";'
expect 0 'an unrelated token' 'const note = "ip login is not a command";'

echo "check-cli-ui.test: test files are exempt"

# The regression test for the break asserts on the strings it forbids, so
# the guard has to skip the test files or it would flag its own proof.
test_file="${work_dir}/case.test.tsx"
printf '%s\n' 'expect(screen.queryByText("1p login")).toBeNull();' > "${test_file}"
actual=0
bash "${checker}" --file "${test_file}" > "${work_dir}/out.txt" 2>&1 || actual=$?
if [[ "${actual}" -eq 0 ]]; then
  printf '  ok   %s\n' 'a test file asserting the absence of 1p login'
else
  printf '  FAIL %s (expected exit 0, got %s)\n' 'a test file asserting the absence of 1p login' "${actual}"
  sed 's/^/       /' "${work_dir}/out.txt"
  failures=$((failures + 1))
fi

echo "check-cli-ui.test: the real surfaces must be clean"

actual=0
bash "${checker}" > "${work_dir}/out.txt" 2>&1 || actual=$?
if [[ "${actual}" -eq 0 ]]; then
  printf '  ok   %s\n' 'the product UI has no 1p command'
else
  printf '  FAIL %s (expected exit 0, got %s)\n' 'the product UI has no 1p command' "${actual}"
  sed 's/^/       /' "${work_dir}/out.txt"
  failures=$((failures + 1))
fi

if [[ ${failures} -ne 0 ]]; then
  echo "check-cli-ui.test: ${failures} case(s) failed" >&2
  exit 1
fi

echo "check-cli-ui.test: all cases passed"
exit 0
