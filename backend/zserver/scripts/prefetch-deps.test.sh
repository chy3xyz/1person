#!/usr/bin/env bash
set -uo pipefail

# Regression test: the dependency prefetcher must understand both manifest
# forms.
#
# `build.zig.zon` pins the upstream release assets
# (`https://github.com/OWNER/REPO/releases/download/TAG/ASSET`), while
# zfinal's own `zent` dependency is still a `git+https://` remote. The
# prefetcher only understood the git form, so a release-asset pin was skipped
# with "not a github.com git dependency" and the global package cache was
# never seeded — `zig build` then needed the network that the prefetch was
# supposed to make unnecessary.
#
# The test is network-free: it only checks which candidate URLs the
# prefetcher derives from a manifest URL, and that an unsupported URL is
# rejected instead of silently producing a bogus candidate.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SCRIPT="${ROOT_DIR}/backend/zserver/scripts/prefetch-deps.sh"

fail() {
  echo "FAIL: $1"
  exit 1
}

tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/1person-prefetch-urls.XXXXXX")"
trap 'rm -rf "$tmp_dir"' EXIT

# Pull the function out of the script: the script is not sourceable, because
# it runs the prefetch as soon as it is read.
awk '/^tarball_urls_for\(\) \{/,/^\}$/' "$SCRIPT" > "$tmp_dir/urls.sh"
if ! grep -q 'codeload.github.com' "$tmp_dir/urls.sh"; then
  fail "could not extract tarball_urls_for from ${SCRIPT}"
fi

# shellcheck disable=SC1091
. "$tmp_dir/urls.sh"

expect_urls() {
  local label="$1" expected="$2" actual="$3"
  if [ "$actual" != "$expected" ]; then
    echo "FAIL: ${label}"
    echo "  expected:"
    printf '%s\n' "$expected" | sed 's/^/    /'
    echo "  actual:"
    printf '%s\n' "$actual" | sed 's/^/    /'
    exit 1
  fi
  echo "ok: ${label}"
}

# --- 1. a release asset ------------------------------------------------------
# The tag archive comes first: codeload stays reachable when github.com does
# not, and both serve the same tree.
actual="$(tarball_urls_for \
  'https://github.com/chy3xyz/zfinal/releases/download/v0.28.16/zfinal-v0.28.16.tar.gz')"
expected="https://codeload.github.com/chy3xyz/zfinal/tar.gz/v0.28.16
https://github.com/chy3xyz/zfinal/releases/download/v0.28.16/zfinal-v0.28.16.tar.gz"
expect_urls "release asset resolves to the tag archive and the asset" \
  "$expected" "$actual"

# --- 2. a git remote (zfinal's own zent dependency) --------------------------
actual="$(tarball_urls_for \
  'git+https://github.com/chy3xyz/zent?ref=v0.97.6#a80b44cc29bd63027184dd612c1cbe4376709a3e')"
expected="https://codeload.github.com/chy3xyz/zent/tar.gz/a80b44cc29bd63027184dd612c1cbe4376709a3e
https://github.com/chy3xyz/zent/archive/a80b44cc29bd63027184dd612c1cbe4376709a3e.tar.gz"
expect_urls "git remote resolves to the commit archive and the archive endpoint" \
  "$expected" "$actual"

# --- 3. an unsupported URL is rejected ---------------------------------------
actual="$(tarball_urls_for 'https://example.com/pkg.tar.gz' 2>/dev/null)"
if [ -n "$actual" ]; then
  fail "an unsupported URL must not produce candidates, got: ${actual}"
fi
echo "ok: an unsupported URL is rejected"

# --- 4. a malformed release URL is rejected ----------------------------------
actual="$(tarball_urls_for \
  'https://github.com/chy3xyz/zfinal/releases/download/' 2>/dev/null)"
if [ -n "$actual" ]; then
  fail "a malformed release URL must not produce candidates, got: ${actual}"
fi
echo "ok: a malformed release URL is rejected"

echo "prefetch-deps url handling ok"
