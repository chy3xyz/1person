#!/usr/bin/env bash
# Tests for check_cli_docs.sh — the guard that keeps the documented CLI
# commands in sync with the shipped command tree.
#
# A guard nobody tests is a guard that quietly stops guarding, so each rule
# gets a case that must fail and a case that must pass.
#
# Usage: bash scripts/check_cli_docs.test.sh
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
checker="${script_dir}/check_cli_docs.sh"

if [[ ! -f "${checker}" ]]; then
  echo "check-cli-docs.test: cannot find ${checker}" >&2
  exit 1
fi

work_dir="$(mktemp -d)"
trap 'rm -rf "${work_dir}"' EXIT

failures=0

# expect <expected exit code> <name> <document body>
expect() {
  local expected="$1" name="$2" body="$3" file actual
  file="${work_dir}/case.md"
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

echo "check-cli-docs.test: unknown commands must fail"

expect 1 'setup wizard' '```bash
1person setup
```'
expect 1 'setup self-host' '```bash
1person setup self-host
```'
expect 1 'auth status' '```bash
1person auth status
```'
expect 1 'workspace list' '```bash
1person workspace list
```'
expect 1 'issue list' '```bash
1person issue list --limit 1
```'
expect 1 'runtime list' '```bash
1person runtime list
```'
expect 1 'config show' '```bash
1person config show
```'

echo "check-cli-docs.test: the CLI has no nested subcommands"

expect 1 'daemon start' '```bash
1person daemon start
```'
expect 1 'daemon stop' '```bash
1person daemon stop
```'
expect 1 'daemon status' '```bash
1person daemon status
```'
expect 1 'daemon logs' '```bash
1person daemon logs -f
```'
expect 1 'config set' '```bash
1person config set server_url http://localhost:8080
```'

echo "check-cli-docs.test: prose mentions count too"

expect 1 'prose names a missing command' 'Run `1person setup` to configure everything.'
expect 1 'prose names a missing subcommand' 'Check `1person daemon logs` for details.'

echo "check-cli-docs.test: the real command surface must pass"

expect 0 'login' '```bash
1person login --server_url https://api.1person.xyz --email you@example.com
```'
expect 0 'pair' '```bash
1person pair --workspace_id <workspace-uuid>
```'
expect 0 'daemon' '```bash
1person daemon --runtime_id <runtime-uuid>
```'
expect 0 'workspaces' '```bash
1person workspaces
```'
expect 0 'agents' '```bash
1person agents --workspace_id <workspace-uuid>
```'
expect 0 'issues' '```bash
1person issues --workspace_id <workspace-uuid>
```'
expect 0 'agent' '```bash
1person agent --agent_id <agent-uuid> --workspace_id <workspace-uuid> --local_path /path/to/repo
```'
expect 0 'config' '```bash
1person config
```'
expect 0 'update' '```bash
1person update --target /usr/local/bin/1person
```'
expect 0 'version' '```bash
1person version
```'

echo "check-cli-docs.test: unrelated names must not trip the guard"

expect 0 'kubectl namespace' '```bash
kubectl -n 1person create secret generic 1person-secrets
```'
expect 0 'helm release name' '```bash
helm install 1person oci://ghcr.io/chy3xyz/charts/1person
```'
expect 0 'scoop bucket name' '```bash
scoop bucket add 1person https://github.com/chy3xyz/scoop-bucket.git
```'
expect 0 'the binary name on its own' 'The installer puts the binary as `1person`.'
expect 0 'a path ending in the binary name' 'Copy backend/zserver/zig-out/bin/1p /usr/local/bin/1person'
expect 0 'a command that does not exist, mentioned as missing' 'There is no `config set` — the CLI has no writable config subcommand.'
expect 0 'two commands in one sentence' '`1p login` and `1person login` are interchangeable.'
expect 0 'prose without a command' 'The daemon runs in the foreground; stop it with Ctrl-C.'

echo "check-cli-docs.test: the repository's own documents must pass"

actual=0
bash "${checker}" > "${work_dir}/out.txt" 2>&1 || actual=$?
if [[ "${actual}" -eq 0 ]]; then
  printf '  ok   %s\n' "all documented surfaces"
else
  printf '  FAIL %s (exit %s)\n' "all documented surfaces" "${actual}"
  sed 's/^/       /' "${work_dir}/out.txt"
  failures=$((failures + 1))
fi

if [[ ${failures} -gt 0 ]]; then
  echo "check-cli-docs.test: ${failures} case(s) failed" >&2
  exit 1
fi

echo "check-cli-docs.test: all cases passed"
exit 0
