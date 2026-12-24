#!/usr/bin/env bash
# Leave out of an environments build each installable whose closure needs a
# source listed in .github/gone-sources.txt (upstream took it down) that no
# substituter this job reads has and whose download still fails. Every other
# installable, and every unlisted source, builds and fails as before.
#
#   gone-sources.sh <list> <installable>...   prints the installables to build, one a line
set -euo pipefail

list="$1"
shift
nix="${NIX:-nix}"
(($#)) || exit 0

declare -A why=()
while read -r hash note; do
  why[$hash]="$note"
done < <(sed -E 's/^[[:space:]]*#.*//; /^[[:space:]]*$/d' "$list")
((${#why[@]})) || { printf '%s\n' "$@"; exit 0; }

# What the job would build rather than substitute, Attic and GitHub's cache included.
out="$("$nix" build --dry-run "$@" 2>&1)" || { printf '%s\n' "$out" >&2; exit 1; }
mapfile -t drvs < <(sed -nE 's|^ +(/nix/store/[^ ]+\.drv)$|\1|p' <<<"$out")

# A listed hash among those builds' fixed outputs: try the fetch once.
declare -A dead=()
if ((${#drvs[@]})); then
  while read -r drv hash; do
    [[ -n "${why[$hash]+x}" ]] || continue
    "$nix" build --no-link "$drv^*" >&2 || dead[$drv]="$hash"
  done < <("$nix" derivation show "${drvs[@]}" | jq -r '
    (.derivations // .) | to_entries[]
    | (.key | if startswith("/") then . else "/nix/store/" + . end) as $drv
    | [(.value.outputs[]? | .hash? // empty), .value.env.outputHash?, .value.structuredAttrs.outputHash?]
    | map(select(. != null)) | unique[] | "\($drv) \(.)"')
fi
((${#dead[@]})) || { printf '%s\n' "$@"; exit 0; }

for installable in "$@"; do
  closure="$("$nix" path-info --derivation --recursive "$installable")"
  skip=""
  for drv in "${!dead[@]}"; do
    grep -qxF "$drv" <<<"$closure" && skip="$drv"
  done
  if [[ -z "$skip" ]]; then
    echo "$installable"
    continue
  fi
  hash="${dead[$skip]}"
  name="${installable##*.}"
  msg="$name not built: it needs $hash (${why[$hash]}), which no cache this job reads has and whose download fails. It builds again once a substituter has it (docs/ci-flow.md)."
  echo "::warning title=SKIPPED $name::$msg" >&2
  [[ -z "${GITHUB_STEP_SUMMARY:-}" ]] || echo "**SKIPPED $name**: $msg" >>"$GITHUB_STEP_SUMMARY"
done
