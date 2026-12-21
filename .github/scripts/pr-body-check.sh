#!/usr/bin/env bash
# Fail on a PR body that still says it is unfinished: a placeholder nobody
# filled in (#178's "NUMBERS"), or "Draft until"/"Draft, ..." on a PR marked ready
# (#181, #188).
#   pr-body-check.sh <body-file>
set -euo pipefail

# Code is quoted, not unfinished: `GOTG_GAME_<PLATFORM>` is a name. Blanked, so lines keep their numbers.
# shellcheck disable=SC2016 # backticks, not a command
prose="$(awk '/^ *```/ { code = !code; print ""; next } code { print ""; next } { print }' "$1" | sed -E 's/`[^`]*`//g')"
found="$(grep -nE '\b(NUMBERS|TODO|TBD|FIXME|XXX|PLACEHOLDER)\b|<[A-Z][A-Z_]{2,}>|\{\{[^}]*\}\}|[Dd]raft until|^[*_[:space:]]*Draft\b' <<<"$prose" || true)"
if [[ -n "$found" ]]; then
  while IFS= read -r line; do
    echo "::error title=PR body unfinished::line ${line%%:*}: ${line#*:}"
  done <<<"$found"
  exit 1
fi
echo "PR body has no placeholders and no 'Draft until'."
