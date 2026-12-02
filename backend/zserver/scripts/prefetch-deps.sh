#!/usr/bin/env bash
# Seed the Zig global package cache with zserver's pinned dependencies
# without depending on a working direct download from the package manager.
#
# Usage:
#   bash backend/zserver/scripts/prefetch-deps.sh [zig-prefix]
#   bash backend/zserver/scripts/prefetch-deps.sh --verify
#
# Why this exists
# ---------------
# Zig's package manager downloads a dependency over `std.http.Client`, which
# has two upstream defects that make the download itself unreliable:
#
#   1. `std.http.Client` does not upgrade the proxy CONNECT tunnel to TLS
#      (ziglang/zig#19878), so an `https://` dependency through an HTTP proxy
#      reaches the origin in cleartext and comes back as
#      `400 The plain HTTP request was sent to HTTPS port`.
#   2. The package manager does not retry (ziglang/zig#25120 was closed
#      without merging), so one transient reset takes the whole build down.
#
# A git dependency additionally goes through GitHub's git smart-HTTP
# capability discovery, which fails with
#
#   error: unable to discover remote git server capabilities: HttpConnectionClosing
#
# The manifest pins the upstream *release assets* (a plain HTTPS file
# download) instead of git remotes, so zfinal/zcli no longer go through
# smart-HTTP. zfinal's own `zent` dependency is still a `git+https://`
# remote, so the hop is not gone entirely — which is exactly why this script
# has to keep handling the git form. It also removes one failure mode but
# not the download itself, and a network that needs a proxy still breaks the
# package manager.
#
# The workaround is to fetch the dependency *trees* with a proxy-aware tool
# (curl honours `https_proxy` / `HTTPS_PROXY`, which the Zig package manager
# does not use) and let Zig hash them locally. The package hash covers the
# unpacked tree, not the transport, so a tarball of the tree produces the very
# same hash as the remote URL — the manifest in build.zig.zon does not change.
#
# Once a package is in the global cache under its hash, `zig build` unpacks it
# from there and never touches the network.
#
# Two manifest forms are handled:
#
#   * A release asset: `https://github.com/OWNER/REPO/releases/download/TAG/ASSET`.
#     The tag archive on codeload.github.com and the release asset are the
#     same tree (upstream builds the asset with `git archive` and ships no
#     `.gitattributes`), so both produce the same hash.
#   * A git remote: `git+https://github.com/OWNER/REPO[?ref=TAG]#COMMIT`.
#     Here the tree is taken from GitHub's archive endpoint at the *commit*
#     the manifest pins, not at a tag: a tag and a commit are different trees,
#     and only the commit-SHA archive reproduces the git-based hash byte for
#     byte.
#
# In both cases two hosts are tried, because one of them being unreachable is
# a common way for the build to break: codeload.github.com (which stays up
# when github.com does not) and github.com itself.
#
# Two details make the difference between a cache entry `zig build` can use
# and one it silently rejects:
#
#   * The archive has to be flattened before it is handed to `zig fetch`.
#     Both archive forms wrap every file in a single directory
#     (`zfinal-0.28.13/`, `OWNER-REPO-COMMIT/`), and `zig fetch` keeps that
#     wrapper: it writes the cache tarball as `<hash>/<wrapper>/<files>`.
#     When `zig build` unpacks that later, the tar reader finds a single
#     top-level directory (`<hash>`), looks for `build.zig.zon` directly
#     inside it, does not find it — the package is one level too deep — and
#     treats the package as a "naked" one. The content hash then comes out in
#     the `N-V-__8AA...` form instead of the `name-version-digest` form the
#     manifest declares, and the build fails with "hash mismatch" even though
#     the tree is correct. Flattening the archive first yields the
#     `<hash>/<files>` layout the cache expects.
#   * macOS `tar` writes `._*` AppleDouble sidecars into the tree it creates,
#     which changes the content hash. `COPYFILE_DISABLE=1` keeps them out.
#
# Every download is hash-checked against the manifest before it is accepted,
# so a tampered or truncated archive can never enter the cache, and a host
# that serves a different tree loses to the next candidate host.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ZSERVER_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

VERIFY_ONLY=0
ZIG_PREFIX="${HOME}/.local"
for arg in "$@"; do
  case "${arg}" in
    --verify) VERIFY_ONLY=1 ;;
    *)        ZIG_PREFIX="${arg}" ;;
  esac
done

ZIG="${ZIG_PREFIX}/zig"
if [[ ! -x "${ZIG}" ]]; then
  if command -v zig >/dev/null 2>&1; then
    ZIG="$(command -v zig)"
  else
    echo "error: no zig compiler found (looked for ${ZIG} and \$PATH)" >&2
    echo "       run: bash backend/zserver/scripts/install-zig.sh ${ZIG_PREFIX}" >&2
    exit 1
  fi
fi

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/zserver-prefetch.XXXXXX")"
trap 'rm -rf "${WORK_DIR}"' EXIT

# The global cache root the compiler will use. `zig fetch` honours
# ZIG_GLOBAL_CACHE_DIR, and so does `zig build`, so the two agree.
GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-${HOME}/.cache/zig}"
export ZIG_GLOBAL_CACHE_DIR="${GLOBAL_CACHE_DIR}"

echo "==> zig: $("${ZIG}" version)  (${ZIG})"
echo "==> global package cache: ${GLOBAL_CACHE_DIR}/p"

# Emit "name<TAB>url<TAB>hash" for every dependency in a build.zig.zon.
#
# The dependency blocks look like:
#
#     .zfinal = .{
#         .url = "https://github.com/chy3xyz/zfinal/releases/download/v0.28.13/zfinal-v0.28.13.tar.gz",
#         .hash = "zfinal-0.28.13-6AOMdaTfcQBmInrWzsmgu_s3POSXdspAk0jF6DA1WuX-",
#     },
#
# The `.dependencies = .{` header itself matches the block pattern; it is
# dropped because it carries no url/hash.
read_deps() {
  local zon="$1"
  awk '
    /^[[:space:]]*\.[A-Za-z0-9_]+[[:space:]]*=[[:space:]]*\.{[[:space:]]*$/ {
      if (name != "" && url != "" && hash != "") print name "\t" url "\t" hash
      name = ""; url = ""; hash = ""; have = 1
      if (match($0, /\.[A-Za-z0-9_]+/)) name = substr($0, RSTART + 1, RLENGTH - 1)
      next
    }
    have && /[.]url[[:space:]]*=[[:space:]]*"/ {
      if (match($0, /"[^"]*"/)) url = substr($0, RSTART + 1, RLENGTH - 2)
      next
    }
    have && /[.]hash[[:space:]]*=[[:space:]]*"/ {
      if (match($0, /"[^"]*"/)) hash = substr($0, RSTART + 1, RLENGTH - 2)
      next
    }
    END { if (have && name != "" && url != "" && hash != "") print name "\t" url "\t" hash }
  ' "${zon}"
}

# Candidate download URLs for a pinned dependency, most reliable first.
#
# Two manifest forms are supported:
#
#   https://github.com/OWNER/REPO/releases/download/TAG/ASSET
#       The upstream release asset — a plain HTTPS file download. Two hosts
#       serve the very same tree:
#         codeload.github.com/OWNER/REPO/tar.gz/TAG — the tag archive.
#           Listed first because it stays reachable when github.com itself is
#           not, which is the common failure this script exists for.
#         github.com/OWNER/REPO/releases/download/TAG/ASSET — the asset the
#           manifest actually points at.
#       Both carry the same content hash: Zig hashes the unpacked tree
#       (paths + file contents, filtered by the package's own `.paths`), and
#       upstream builds the release asset with `git archive` while shipping no
#       `.gitattributes`, so the asset and the tag archive are the same tree.
#
#   git+https://github.com/OWNER/REPO[?ref=TAG]#COMMIT
#       A git remote. The tree comes from GitHub's archive endpoint at the
#       *commit* the manifest pins, not at a tag: a tag and a commit are
#       different trees, and only the commit-SHA archive reproduces the
#       git-based hash byte for byte.
#
# Every candidate is hash-checked before it is accepted, so a host that serves
# a different tree simply loses to the next candidate instead of poisoning
# the cache.
tarball_urls_for() {
  local url="$1"

  case "${url}" in
    https://github.com/*/releases/download/*)
      if [[ ! "${url}" =~ ^https://github\.com/([^/]+)/([^/]+)/releases/download/([^/]+)/(.+)$ ]]; then
        return 1
      fi
      local owner="${BASH_REMATCH[1]}"
      local name="${BASH_REMATCH[2]}"
      local tag="${BASH_REMATCH[3]}"
      local asset="${BASH_REMATCH[4]}"
      printf 'https://codeload.github.com/%s/%s/tar.gz/%s\n' "${owner}" "${name}" "${tag}"
      printf 'https://github.com/%s/%s/releases/download/%s/%s\n' "${owner}" "${name}" "${tag}" "${asset}"
      return 0
      ;;
    git+https://*)
      local rest="${url#git+https://}"
      local repo="${rest%%#*}"
      local commit="${rest##*#}"
      local owner_repo="${repo%%\?*}"
      if [[ "${owner_repo}" != github.com/* ]]; then
        return 1
      fi
      local path="${owner_repo#github.com/}"
      local owner="${path%%/*}"
      local name="${path#*/}"
      printf 'https://codeload.github.com/%s/%s/tar.gz/%s\n' "${owner}" "${name}" "${commit}"
      printf 'https://%s/archive/%s.tar.gz\n' "${owner_repo}" "${commit}"
      return 0
      ;;
  esac

  return 1
}

# cache_entry_root <tarball>
#
# Prints the single top-level directory of the tarball — the package root —
# and fails when the tarball has more than one.
cache_entry_root() {
  local tarball="$1"
  local list_file="${WORK_DIR}/cache-listing.txt"
  local roots_file="${WORK_DIR}/cache-roots.txt"
  local count
  tar -tzf "${tarball}" > "${list_file}" 2>/dev/null || return 1
  sed 's|^\./||' "${list_file}" \
    | awk -F/ 'NF > 0 && $1 != "" { print $1 }' \
    | sort -u > "${roots_file}"
  count="$(wc -l < "${roots_file}" | tr -d ' ')"
  [[ "${count}" -eq 1 ]] || return 1
  head -n 1 "${roots_file}"
}

# cache_entry_ok <tarball> <expect-manifest 0|1>
#
# A cache entry is usable by `zig build` when the tar reader sees exactly one
# top-level directory — the package root — and the package's manifest sits
# directly inside it. Entries that keep an extra wrapper directory are
# rejected, because the manifest then goes missing and the package is
# downgraded to a "naked" one.
cache_entry_ok() {
  local tarball="$1"
  local expect_manifest="$2"
  local root
  root="$(cache_entry_root "${tarball}")" || return 1
  if [[ "${expect_manifest}" -eq 1 ]]; then
    grep -qxF -- "${root}/build.zig.zon" "${WORK_DIR}/cache-listing.txt" || return 1
  fi
  return 0
}

fetched=0
skipped=0
failed=0

# Dependency graphs are walked recursively, so a package that (directly or
# indirectly) depends on itself must not send the walk into a loop.
VISITED_FILE="${WORK_DIR}/visited.txt"
: > "${VISITED_FILE}"
mark_visited() {
  local key="$1"
  if grep -qxF -- "${key}" "${VISITED_FILE}" 2>/dev/null; then
    return 1
  fi
  printf '%s\n' "${key}" >> "${VISITED_FILE}"
  return 0
}

# prefetch_one <url> <hash>
#
# Seeds the cache for one dependency and writes the path of the dependency's
# own build.zig.zon to $CHILD_ZON_FILE, so the caller can recurse into it.
# All human-readable output goes to stderr on purpose: stdout stays reserved
# for the machine-readable result.
CHILD_ZON_FILE=""
prefetch_one() {
  local url="$1"
  local want_hash="$2"
  local candidates tmp_tarball got_hash extract_dir tree_root flat_tarball root
  local cache_tarball="${GLOBAL_CACHE_DIR}/p/${want_hash}.tar.gz"
  local attempt=0 candidate last_error=""

  CHILD_ZON_FILE=""

  candidates="$(tarball_urls_for "${url}")" || {
    echo "    SKIP     ${url}" >&2
    echo "             (not a supported github.com dependency form; zig build will fetch it)" >&2
    return 0
  }

  # An existing entry is only usable when its layout is the one `zig build`
  # expects; a malformed one is dropped and rebuilt.
  if [[ -f "${cache_tarball}" ]]; then
    if cache_entry_ok "${cache_tarball}" 1; then
      echo "    cached   ${want_hash}" >&2
      skipped=$((skipped + 1))
      # The dependency may have dependencies of its own. Read them from the
      # manifest inside the cached package, so the walk continues instead of
      # stopping at the first hit.
      root="$(cache_entry_root "${cache_tarball}")"
      CHILD_ZON_FILE="${WORK_DIR}/cached-${want_hash}.zon"
      if ! tar -xzf "${cache_tarball}" -O "${root}/build.zig.zon" \
           > "${CHILD_ZON_FILE}" 2>/dev/null; then
        CHILD_ZON_FILE=""
      fi
      return 0
    fi
    echo "    STALE    ${want_hash} (bad layout, rebuilding)" >&2
    rm -f "${cache_tarball}"
  fi

  # Try every candidate host. A candidate that cannot be downloaded, cannot be
  # unpacked, or yields a different tree is skipped: only a candidate whose
  # content hash equals the manifest's is accepted. That keeps a host that
  # serves a subtly different archive (a tag archive vs. the release asset,
  # say) from poisoning the cache.
  while IFS= read -r candidate; do
    [[ -n "${candidate}" ]] || continue
    attempt=$((attempt + 1))
    tmp_tarball="${WORK_DIR}/dl-${attempt}-$(basename "${candidate}")"
    echo "    fetch    ${candidate}" >&2
    # --http1.1: GitHub's archive endpoint intermittently breaks the HTTP/2
    # framing on some networks ("Error in the HTTP2 framing layer"), and
    # HTTP/1.1 is what git itself negotiates here anyway.
    #
    # The timeouts matter as much as the retry: a stalled connection is not
    # an error, so without --connect-timeout / --max-time / --speed-limit
    # curl can sit on a dead socket forever instead of failing over to the
    # next URL.
    if ! curl -fsSL --http1.1 \
         --retry 3 --retry-delay 1 --retry-all-errors \
         --connect-timeout 15 --max-time 300 \
         --speed-time 30 --speed-limit 1024 \
         -o "${tmp_tarball}" "${candidate}"; then
      echo "    retry    ${candidate} did not work" >&2
      last_error="download failed for every candidate host"
      continue
    fi

    # Unpack the archive and locate the package root inside it. Both the
    # release asset and the GitHub archive wrap the tree in a single
    # directory (`zfinal-0.28.13/`, `OWNER-REPO-COMMIT/`).
    extract_dir="${WORK_DIR}/ex-${want_hash}-${attempt}"
    rm -rf "${extract_dir}"
    mkdir -p "${extract_dir}"
    if ! tar -xzf "${tmp_tarball}" -C "${extract_dir}"; then
      echo "    retry    ${candidate} is not a readable archive" >&2
      last_error="download failed for every candidate host"
      continue
    fi
    tree_root=""
    if [[ -f "${extract_dir}/build.zig.zon" ]]; then
      tree_root="${extract_dir}"
    else
      for root in "${extract_dir}"/*/; do
        if [[ -f "${root}build.zig.zon" ]]; then
          tree_root="${root}"
          break
        fi
      done
    fi
    if [[ -z "${tree_root}" ]]; then
      echo "    retry    ${candidate} has no package root (no build.zig.zon)" >&2
      last_error="no package root found in any candidate archive"
      continue
    fi

    # Flatten the tree: this is what keeps the cache entry at `<hash>/<files>`
    # instead of `<hash>/<wrapper>/<files>`.
    flat_tarball="${WORK_DIR}/flat-${want_hash}.tar.gz"
    rm -f "${flat_tarball}"
    (cd "${tree_root}" && COPYFILE_DISABLE=1 tar -czf "${flat_tarball}" \
        --exclude='._*' --exclude='.DS_Store' .)

    # `zig fetch` on a local tarball computes the same package hash as the
    # remote URL (the hash covers the unpacked tree) and stores the package in
    # the global cache under that hash. It prints the hash it computed.
    if ! got_hash="$("${ZIG}" fetch "file://${flat_tarball}" 2>/dev/null | tail -1)"; then
      echo "    retry    zig could not hash ${candidate}" >&2
      last_error="zig could not hash the downloaded tree"
      continue
    fi
    if [[ "${got_hash}" != "${want_hash}" ]]; then
      echo "    MISMATCH ${candidate}" >&2
      echo "             wanted ${want_hash}" >&2
      echo "             got     ${got_hash}" >&2
      last_error="every candidate host served a different tree"
      continue
    fi

    CHILD_ZON_FILE="${tree_root}build.zig.zon"

    if ! cache_entry_ok "${cache_tarball}" 1; then
      echo "    FAILED   cache entry has an unusable layout: ${cache_tarball}" >&2
      failed=$((failed + 1))
      return 1
    fi

    echo "    ok       ${want_hash}" >&2
    fetched=$((fetched + 1))
    return 0
  done <<< "${candidates}"

  echo "    FAILED   could not fetch ${url}" >&2
  [[ -n "${last_error}" ]] && echo "             ${last_error}" >&2
  failed=$((failed + 1))
  return 1
}

# prefetch_zon <path-to-build.zig.zon> <label>
prefetch_zon() {
  local zon="$1"
  local label="$2"
  [[ -f "${zon}" ]] || return 0

  echo "==> ${label}" >&2
  local name url hash
  while IFS=$'\t' read -r name url hash; do
    [[ -n "${name}" && -n "${url}" && -n "${hash}" ]] || continue
    mark_visited "${hash}" || continue
    echo "  ${name}:" >&2
    prefetch_one "${url}" "${hash}" || return 1
    # The dependency may itself have dependencies (zfinal pulls in zent, and
    # zent pulls in zcli).
    if [[ -n "${CHILD_ZON_FILE}" && -f "${CHILD_ZON_FILE}" ]]; then
      prefetch_zon "${CHILD_ZON_FILE}" "${name} (transitive)" || return 1
    fi
  done < <(read_deps "${zon}")
}

if [[ "${VERIFY_ONLY}" -eq 1 ]]; then
  missing=0

  # verify_zon <path-to-build.zig.zon> <label>
  #
  # Checks the cache for every dependency in the manifest, and for their
  # dependencies in turn: a package whose own manifest names further
  # packages needs those in the cache as well.
  verify_zon() {
    local zon="$1"
    local label="$2"
    [[ -f "${zon}" ]] || return 0

    echo "==> ${label}" >&2
    local name url hash cache_tarball root child_zon
    while IFS=$'\t' read -r name url hash; do
      [[ -n "${name}" && -n "${url}" && -n "${hash}" ]] || continue
      mark_visited "${hash}" || continue
      cache_tarball="${GLOBAL_CACHE_DIR}/p/${hash}.tar.gz"
      if [[ ! -f "${cache_tarball}" ]]; then
        echo "    MISSING  ${name} ${hash}" >&2
        missing=$((missing + 1))
        continue
      fi
      if ! cache_entry_ok "${cache_tarball}" 1; then
        echo "    MALFORMED ${name} ${hash}" >&2
        missing=$((missing + 1))
        continue
      fi
      echo "    present  ${name} ${hash}" >&2

      root="$(cache_entry_root "${cache_tarball}")"
      child_zon="${WORK_DIR}/manifest-${hash}.zon"
      if ! tar -xzf "${cache_tarball}" -O "${root}/build.zig.zon" > "${child_zon}" 2>/dev/null; then
        continue
      fi
      verify_zon "${child_zon}" "${name} (transitive)"
    done < <(read_deps "${zon}")
  }

  verify_zon "${ZSERVER_DIR}/build.zig.zon" "dependencies of backend/zserver"
  if [[ "${missing}" -ne 0 ]]; then
    echo "error: ${missing} package(s) missing or malformed in ${GLOBAL_CACHE_DIR}/p" >&2
    exit 1
  fi
  echo "==> cache is complete" >&2
  exit 0
fi

prefetch_zon "${ZSERVER_DIR}/build.zig.zon" "direct dependencies of backend/zserver"

echo
echo "==> done: ${fetched} fetched, ${skipped} already cached, ${failed} failed" >&2
if [[ "${failed}" -ne 0 ]]; then
  exit 1
fi
echo "    'zig build' now resolves the packages from the cache and needs no network." >&2
