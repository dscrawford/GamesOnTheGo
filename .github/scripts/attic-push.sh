#!/usr/bin/env bash
# Push what a job built to Attic within a deadline, and never fail the job.
# attic-action's post step pushed every new path with no limit: the pengvin
# check's ~780 crate and toolchain paths held its job past the timeout after a
# green build (run 53216634374). So first the closures of what the check is
# built from, which is what lets the next run substitute instead of build, and
# then the rest of what this job added, while time is left.
#
#   attic-push.sh snapshot <file>                          before the build
#   attic-push.sh push <file> <seconds> <installable>...   after it
set -uo pipefail

nix="${GOTG_NIX:-nix}"
nix_store="${GOTG_NIX_STORE:-nix-store}"
attic="${GOTG_ATTIC:-attic}"
cache="${ATTIC_CACHE:-gotg}"

store_paths() {
  "$nix" path-info --all | grep -vE '\.(drv|drv\.chroot|check|lock)$' | sort -u
}

case "${1:-}" in
  snapshot)
    store_paths >"$2"
    exit 0
    ;;
  push) ;;
  *)
    echo "usage: attic-push.sh snapshot <file> | push <file> <seconds> <installable>..." >&2
    exit 2
    ;;
esac
before="$2" deadline="$3"
shift 3

command -v "$attic" >/dev/null || {
  echo "::notice::no attic client (the cache is off); nothing pushed"
  exit 0
}

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

for installable in "$@"; do
  drv="$("$nix" path-info --derivation "$installable")" || continue
  "$nix_store" -q --outputs "$drv"
  "$nix_store" -q --references "$drv" | grep '\.drv$' | xargs -r "$nix_store" -q --outputs
done | sort -u >"$work/wanted"
# A path substituted from a cache never had its inputs fetched: skip those.
xargs -r "$nix_store" --check-validity --print-invalid <"$work/wanted" | sort -u >"$work/invalid"
comm -23 "$work/wanted" "$work/invalid" | xargs -r "$nix_store" -qR | sort -u >"$work/first"
store_paths | comm -13 <(sort -u "$before") - | comm -23 - "$work/first" >"$work/rest"

push() {
  local list="$1" what="$2" n left rc
  n="$(wc -l <"$list")"
  ((n > 0)) || return 0
  left=$((deadline - SECONDS))
  if ((left <= 0)); then
    echo "::warning title=Attic push cut short::no time left for $n $what path(s); the next run builds them"
    return 1
  fi
  echo "Pushing $n $what path(s) to $cache (${left}s left)"
  timeout "$left" "$attic" push --stdin "$cache" <"$list"
  rc=$?
  case "$rc" in
    0) return 0 ;;
    124) echo "::warning title=Attic push cut short::not all $n $what path(s) were pushed in ${deadline}s; the next run builds what is missing" ;;
    *) echo "::warning title=Attic push failed::attic push exited $rc for the $what paths" ;;
  esac
  return 1
}

push "$work/first" "input" && push "$work/rest" "other"
exit 0
