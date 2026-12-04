#!/usr/bin/env bash
# Fail when the product UI tells someone to run a `1p` command.
#
# The binary has two names, and they are not interchangeable:
#
#   * `1person` — what `scripts/install.sh`, the Homebrew formula and the
#     desktop app's bundled CLI are all called. This is the name a user
#     gets.
#   * `1p` — what a build from source produces (`backend/zserver/zig-out/
#     bin/1p`).
#
# The product UI is only ever reached by someone who installed the CLI, so
# a `1p …` in the UI is a command that cannot run: the shell answers
# `1p: command not found`. That is exactly the break the install step and
# the following command used to have — the UI showed the install command
# and then told the user to run `1p login`.
#
# The docs site is deliberately left out: it describes building the CLI
# from source, where `1p` is the right name.
#
# Usage:
#   bash scripts/check_cli_ui.sh          # check the product UI surfaces
#   bash scripts/check_cli_ui.sh --list   # print the real command set
#   bash scripts/check_cli_ui.sh --file X # check one file
set -uo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "${script_dir}/../../.." && pwd)"
main_zig="${repo_root}/backend/zserver/src/cli/main.zig"

list_mode=0
scan_files=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --list) list_mode=1; shift ;;
    --file)
      if [[ $# -lt 2 ]]; then
        echo "check-cli-ui: --file needs a path" >&2
        exit 2
      fi
      scan_files+=("$2"); shift 2 ;;
    *)
      echo "check-cli-ui: unknown option '$1'" >&2
      exit 2 ;;
  esac
done

if [[ ! -f "${main_zig}" ]]; then
  echo "check-cli-ui: cannot find ${main_zig}" >&2
  exit 1
fi

# The command tree: the fields of the Root struct in the CLI entry point.
# Read line by line instead of using `mapfile` — macOS still ships bash 3.2.
COMMANDS=()
while IFS= read -r cmd; do
  [[ -n "${cmd}" ]] && COMMANDS+=("${cmd}")
done < <(
  awk '/^const Root = struct \{/,/^\};/' "${main_zig}" |
    sed -n 's/^    \([a-z][a-z0-9_]*\): [A-Z].*/\1/p' |
    sort -u
)

if [[ ${#COMMANDS[@]} -eq 0 ]]; then
  echo "check-cli-ui: could not parse the command tree from ${main_zig}" >&2
  exit 1
fi

if [[ ${list_mode} -eq 1 ]]; then
  printf '%s\n' "${COMMANDS[@]}"
  exit 0
fi

# The surfaces a user-facing command can hide in: the shared view package,
# the web app, the desktop app and the mobile app. Source files only —
# build output and dependencies are skipped.
UI_DIRS=(
  "${repo_root}/frontend/packages/views"
  "${repo_root}/frontend/apps/web"
  "${repo_root}/frontend/apps/desktop"
  "${repo_root}/frontend/apps/mobile"
)

UI_FILES=()
if [[ ${#scan_files[@]} -gt 0 ]]; then
  UI_FILES=("${scan_files[@]}")
else
  while IFS= read -r file; do
    UI_FILES+=("${file}")
  done < <(
    for dir in "${UI_DIRS[@]}"; do
      [[ -d "${dir}" ]] || continue
      find "${dir}" \
        \( -name node_modules -o -name .next -o -name dist -o -name build \
        -o -name out -o -name coverage -o -name __tests__ \) -prune -o \
        -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.json' \) -print
    done | sort
  )
fi

status=0

for file in "${UI_FILES[@]}"; do
  [[ -f "${file}" ]] || continue
  # Test files assert on the strings they forbid ("expect(...).not.toHave-
  # TextContent('1p login')"), so a literal there is the test doing its
  # job, not the UI teaching a broken command.
  case "${file}" in
    *.test.ts | *.test.tsx | *.spec.ts | *.spec.tsx) continue ;;
  esac
  while IFS=$'\t' read -r lineno text; do
    [[ -n "${lineno}" ]] || continue
    printf 'check-cli-ui: %s:%s  wrong binary name: %s\n' \
      "${file#"${repo_root}/"}" "${lineno}" "$(printf '%s' "${text}" | sed -n 's/.*\(1p [a-z][a-z_]*\).*/\1/p' | head -1)"
    printf '    %s\n' "${text}"
    status=1
  done < <(
    awk -v allowed="$(printf '%s\n' "${COMMANDS[@]}" | paste -sd'|' -)" '
      function is_command(c) {
        return (allowed != "" && index("|" allowed "|", "|" c "|") > 0)
      }
      {
        rest = $0
        while (match(rest, /(^|[^0-9A-Za-z_-])1p [a-z][a-z_]*/)) {
          chunk = substr(rest, RSTART, RLENGTH)
          cmd = chunk
          sub(/^.*1p /, "", cmd)
          if (is_command(cmd)) {
            print NR "\t" $0
          }
          rest = substr(rest, RSTART + RLENGTH)
        }
      }
    ' "${file}"
  )
done

if [[ ${status} -ne 0 ]]; then
  cat >&2 <<EOF

check-cli-ui: the product UI above tells a user to run a \`1p\` command.
  \`1p\` is what a build from source produces; every installer puts the
  binary at \`1person\`, so that command cannot run. Use \`1person\` —
  the desktop app's bundled CLI and the Homebrew formula use that name too.
EOF
  exit 1
fi

echo "check-cli-ui: no \`1p\` commands in ${#UI_FILES[@]} UI files"
exit 0
