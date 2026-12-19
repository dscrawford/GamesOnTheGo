#!/usr/bin/env bash
# Say in one line why a `nix build` failed. A throttled cache logs errors in
# runs that failed for other reasons, so it is the verdict only when nothing else is.
#   nix-verdict.sh <build.log>
set -euo pipefail

log="$1"

verdict() {
  local title="$1" line="$2"
  echo "$line"
  echo "::error title=$title::$line"
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || echo "**$title**: $line" >>"$GITHUB_STEP_SUMMARY"
}

# Build output is prefixed "<drv name>> ": bats, pytest and cargo each name a failure their way.
tests="$(sed -nE \
  -e 's/^([^ ]+)> not ok [0-9]+ (.*)/\1: \2/p' \
  -e 's/^([^ ]+)> FAILED ([^ ]+).*/\1: \2/p' \
  -e 's/^([^ ]+)> test ([^ ]+) \.\.\. FAILED$/\1: \2/p' \
  "$log" | sort -u | head -5)"

# A fixed-output fetch: the last URL it tried, and the HTTP status that ended it.
fetches="$(awk '
  match($0, /^[^ ]+> trying /) { url[substr($1, 1, length($1) - 1)] = substr($0, RLENGTH + 1) }
  match($0, /^[^ ]+> curl: \(22\) .*error: [0-9]+/) {
    p = substr($1, 1, length($1) - 1); n = split($0, w, " ")
    if (!(p in seen)) { seen[p]; print url[p] " returned " w[n] }
  }' "$log" | head -5)"
hashes="$(sed -nE "s/^error: hash mismatch in fixed-output derivation '[^-]+-([^']+)\.drv'.*/\1/p" "$log" | sort -u | head -5)"

# A derivation whose own builder failed, not one that only waited on it.
builds="$(awk -F'\047' '
  /error: Cannot build \047/ { drv = $2; next }
  drv != "" && /Reason: builder failed/ { print drv }
  { drv = "" }
  /error: builder for \047.*\047 failed/ { print $2 }
' "$log" | sed -E 's|^/nix/store/[a-z0-9]+-||; s|\.drv$||' | sort -u | head -5)"

cache=""
if grep -qE 'throttled Magic Nix Cache|rate limit exceeded|no substituter that can build it' "$log"; then
  cache=" (GitHub throttled the cache too; that is not why)"
fi
list() { paste -sd ';' - | sed 's/;/; /g'; }

if [[ -n "$tests" ]]; then
  verdict "failed on a test" "failed on a test, not on the cache: $(list <<<"$tests")$cache"
elif [[ -n "$fetches" ]]; then
  verdict "failed on a download" "failed on a download, not on the cache: $(list <<<"$fetches")$cache"
elif [[ -n "$hashes" ]]; then
  verdict "failed on a download" "a download's hash changed upstream, not the cache: $(list <<<"$hashes")$cache"
elif [[ -n "$builds" ]]; then
  verdict "failed in a build" "failed in a build, not on the cache: $(list <<<"$builds")$cache"
elif [[ -n "$cache" ]]; then
  verdict "failed on the cache" \
    "failed on the cache, not on a test: GitHub throttled Magic Nix Cache and nothing built failed. Re-run the job."
else
  verdict "failed before building" "failed before any build ran (evaluation?): see the first error above"
fi
