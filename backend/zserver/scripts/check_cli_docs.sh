#!/usr/bin/env bash
# Fail when a user-facing document tells someone to run a `1p` / `1person`
# command the shipped CLI does not have.
#
# The CLI command tree is the single source of truth. The docs drifted away
# from it repeatedly: `setup`, `setup self-host`, `daemon start|stop|status|
# logs`, `config set`, `auth status`, `issue list`, `workspace list` and
# `runtime list` were all documented while the Zig CLI never had them. Every
# one of them fails at runtime — `error: TooManyPositionalArgs` for the
# subcommand forms, `error: UnknownCommand` for the rest — so a reader who
# follows the docs hits an error instead of a daemon.
#
# What is checked, and how strictly:
#
#   Fenced code blocks — the instructions a reader actually runs.
#     1. The command must be the first thing on the line (a `$ ` prompt is
#        allowed), so `kubectl -n 1person create ...` and `helm install
#        1person ...` are not mistaken for CLI invocations — `1person` there
#        is a namespace or a release name.
#     2. The word after the binary must be a command in the tree.
#     3. The CLI has no nested subcommands, so the token after the command
#        must be a flag (`--…`), a comment, or the end of the line.
#        `1person daemon start` is caught by this rule even though `daemon`
#        itself is a real command.
#
#   Inline code spans — prose that mentions a command.
#     Only the command name is checked, because prose legitimately mentions
#     commands that do not exist in order to say so ("There is no `config
#     set`").
#
# Design documents and drafts are deliberately left out: CLI_AND_DAEMON.md
# and frontend/docs/** describe the target design and mark their planned
# commands inline.
#
# Usage:
#   bash scripts/check_cli_docs.sh          # check the documented surfaces
#   bash scripts/check_cli_docs.sh --list   # print the real command set
#   bash scripts/check_cli_docs.sh --file README.md   # check one document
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
        echo "check-cli-docs: --file needs a path" >&2
        exit 2
      fi
      scan_files+=("$2"); shift 2 ;;
    *)
      echo "check-cli-docs: unknown option '$1'" >&2
      exit 2 ;;
  esac
done

if [[ ! -f "${main_zig}" ]]; then
  echo "check-cli-docs: cannot find ${main_zig}" >&2
  exit 1
fi

# The command tree: the fields of the Root struct in the CLI entry point.
# Every one of them is a top-level command, and the CLI has no subcommands.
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
  echo "check-cli-docs: could not parse the command tree from ${main_zig}" >&2
  exit 1
fi

if [[ ${list_mode} -eq 1 ]]; then
  printf '%s\n' "${COMMANDS[@]}"
  exit 0
fi

# Cross-check the parsed tree against the built binary when it is around: a
# parser that silently starts matching the wrong block would otherwise turn
# this guard into a no-op.
binary="${repo_root}/backend/zserver/zig-out/bin/1p"
if [[ -x "${binary}" ]]; then
  help_commands=$("${binary}" --help 2>/dev/null |
    sed -n 's/^   \([a-z][a-z0-9_]*\)  .*/\1/p' | sort -u)
  parsed=$(printf '%s\n' "${COMMANDS[@]}" | sort -u)
  if [[ "${help_commands}" != "${parsed}" ]]; then
    echo "check-cli-docs: the parsed command tree does not match '1p --help'" >&2
    echo "  parsed:  $(echo "${parsed}" | tr '\n' ' ')" >&2
    echo "  binary:  $(echo "${help_commands}" | tr '\n' ' ')" >&2
    exit 1
  fi
fi

# The documented surfaces.
DOCS=(
  "${repo_root}/README.md"
  "${repo_root}/README.zh-CN.md"
  "${repo_root}/SELF_HOSTING.md"
  "${repo_root}/SELF_HOSTING_ADVANCED.md"
  "${repo_root}/SELF_HOSTING_AI.md"
  "${repo_root}/CLI_INSTALL.md"
)

while IFS= read -r mdx; do
  DOCS+=("${mdx}")
done < <(find "${repo_root}/frontend/apps/docs/content/docs" -name '*.mdx' -type f | sort)

# An explicit file list replaces the default surfaces — that is how the
# checker is tested against a document that is known to be wrong.
if [[ ${#scan_files[@]} -gt 0 ]]; then
  DOCS=("${scan_files[@]}")
fi

status=0

for doc in "${DOCS[@]}"; do
  [[ -f "${doc}" ]] || continue
  # Emit "<lineno>\t<kind>\t<word>\t<line text>" for every offending
  # invocation.
  while IFS=$'\t' read -r lineno kind word text; do
    [[ -n "${lineno}" ]] || continue
    printf 'check-cli-docs: %s:%s  %s: %s\n' \
      "${doc#"${repo_root}/"}" "${lineno}" "${kind}" "${word}"
    printf '    %s\n' "${text}"
    status=1
  done < <(
    awk -v allowed="$(printf '%s\n' "${COMMANDS[@]}" | paste -sd'|' -)" '
      function is_command(c) {
        return (allowed != "" && index("|" allowed "|", "|" c "|") > 0)
      }
      function strip(s) {
        gsub(/^[`"'"'"'([{]+/, "", s)
        gsub(/[`"'"'"')\]}.:,;!?]+$/, "", s)
        return s
      }
      function is_binary(s) { return (s == "1p" || s == "1person") }
      # Is the token a plausible command name? `<version>` and `\` are not.
      function is_word(s) { return (s ~ /^[a-z][a-z0-9_-]*$/) }

      # A code block line: the command has to start the line.
      function check_block(text,   n, parts, cmd, nxt) {
        sub(/^[ \t]+/, "", text)
        sub(/^\$[ \t]+/, "", text)
        n = split(text, parts, /[ \t]+/)
        if (n < 2) return ""
        if (!is_binary(strip(parts[1]))) return ""
        cmd = strip(parts[2])
        if (!is_word(cmd)) return ""
        if (!is_command(cmd)) return sprintf("unknown command\t%s\t%s", cmd, text)
        if (n >= 3) {
          nxt = strip(parts[3])
          if (nxt != "" && substr(nxt, 1, 2) != "--" && substr(nxt, 1, 1) != "#" &&
              substr(nxt, 1, 1) != ";" && substr(nxt, 1, 1) != "\\") {
            return sprintf("no such subcommand\t%s %s\t%s", cmd, nxt, text)
          }
        }
        return ""
      }

      # A prose line: only the command name and its subcommand are checked,
      # because prose legitimately mentions commands that do not exist in
      # order to say so ("There is no `config set`") — but a span that starts
      # with the binary name is an invocation either way.
      function check_span(span,   n, parts, cmd, nxt) {
        n = split(span, parts, /[ \t]+/)
        if (n < 2) return ""
        if (!is_binary(strip(parts[1]))) return ""
        cmd = strip(parts[2])
        if (!is_word(cmd)) return ""
        if (!is_command(cmd)) return sprintf("unknown command\t%s\t%s", cmd, span)
        if (n >= 3) {
          nxt = strip(parts[3])
          if (nxt != "" && substr(nxt, 1, 2) != "--" && substr(nxt, 1, 1) != "#" &&
              substr(nxt, 1, 1) != ";" && substr(nxt, 1, 1) != "\\") {
            return sprintf("no such subcommand\t%s %s\t%s", cmd, nxt, span)
          }
        }
        return ""
      }

      {
        line = $0
        if (line ~ /^[ \t]*(```|~~~)/) {
          inblock = !inblock
          next
        }
        if (inblock) {
          v = check_block(line)
          if (v != "") print NR "\t" v
          next
        }
        # Every inline code span on this line, scanned on its own — two spans
        # in one sentence are not adjacent tokens.
        rest = line
        while (match(rest, /`[^`]*`/)) {
          v = check_span(substr(rest, RSTART + 1, RLENGTH - 2))
          if (v != "") print NR "\t" v
          rest = substr(rest, RSTART + RLENGTH)
        }
      }
    ' "${doc}"
  )
done

if [[ ${status} -ne 0 ]]; then
  cat >&2 <<EOF

check-cli-docs: the documents above reference commands the CLI does not have.
  The shipped commands are: $(printf '%s ' "${COMMANDS[@]}")
  Fix the document, or implement the command in backend/zserver/src/cli/.
EOF
  exit 1
fi

echo "check-cli-docs: no invented CLI commands in ${#DOCS[@]} documents"
exit 0
