#!/usr/bin/env bash
# Exit 0 when the changed paths (one per line on stdin) need the controller e2e.
#
#   e2e-needed.sh [base-rev] <files
#
# What runs from the checkout (the workflow, these scripts, the Job template)
# needs it. Anything else e2e-paths.sh traces reaches the e2e only through the
# image or runner, so it counts only if their derivations moved: a port's line
# in nix/packages.nix ran 28 minutes for an unchanged image. No base, or one
# that does not evaluate, runs it.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
base="${1:-}"
drvs="${E2E_DRVS:-$here/e2e-drvs.sh}"
direct=(k8s/controllers/ .github/workflows/e2e.yml .github/scripts/e2e-needed.sh
  .github/scripts/e2e-paths.sh .github/scripts/e2e-drvs.sh)
mapfile -t traced < <("$here/e2e-paths.sh")
((${#traced[@]})) || { echo "needs the e2e: e2e-paths.sh traced nothing"; exit 0; }

under() {
  local path="$1" p
  shift
  for p in "$@"; do
    [[ "$path" == "$p" || ("$p" == */ && "$path" == "$p"*) ]] && return 0
  done
  return 1
}

deferred=()
needed=1
while IFS= read -r path; do
  [[ -n "$path" ]] || continue
  if under "$path" "${direct[@]}"; then
    echo "needs the e2e: $path (run from the checkout)"
    needed=0
  elif under "$path" "${traced[@]}"; then
    deferred+=("$path")
  fi
done
[[ "$needed" == 1 ]] || exit 0
((${#deferred[@]})) || exit 1

echo "traced from tests/e2e: ${deferred[*]}"
if [[ -z "$base" || "$base" =~ ^0+$ ]]; then
  echo "needs the e2e: no base to compare the image with"
  exit 0
fi

work="$(mktemp -d)"
tree="$work/base"
# shellcheck disable=SC2329 # run by the trap
cleanup() {
  git worktree remove --force "$tree" >/dev/null 2>&1 || true
  rm -rf "$work"
}
trap cleanup EXIT
if ! { git cat-file -e "$base^{commit}" 2>/dev/null ||
  git fetch --quiet --no-tags --depth=1 origin "$base"; } ||
  ! git worktree add --quiet --detach "$tree" "$base"; then
  echo "needs the e2e: base $base is not fetchable"
  exit 0
fi
"$drvs" "$tree" >"$work/base.json" 2>"$work/base.err" &
pid=$!
if ! "$drvs" . >"$work/head.json" 2>"$work/head.err"; then
  tail -5 "$work/head.err"
  echo "needs the e2e: the image does not evaluate here"
  exit 0
fi
if ! wait "$pid"; then
  tail -5 "$work/base.err"
  echo "needs the e2e: the image does not evaluate at base $base"
  exit 0
fi
moved="$(jq -r --slurpfile b "$work/base.json" 'to_entries[] | select(.value != $b[0][.key]) | .key' "$work/head.json")"
if [[ -n "$moved" ]]; then
  echo "needs the e2e: its $(paste -sd, <<<"$moved") changed"
  exit 0
fi
echo "not needed: the image and the runner are the base's"
exit 1
