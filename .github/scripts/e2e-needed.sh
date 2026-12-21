#!/usr/bin/env bash
# Exit 0 when a changed path (one per line on stdin) is one the controller e2e
# exercises: e2e-paths.sh traces them from tests/e2e.
set -euo pipefail

mapfile -t covered < <("$(dirname "${BASH_SOURCE[0]}")/e2e-paths.sh")
hit=1
while IFS= read -r path; do
  for p in "${covered[@]}"; do
    if [[ "$path" == "$p" || ("$p" == */ && "$path" == "$p"*) ]]; then
      echo "needs the e2e: $path"
      hit=0
      break
    fi
  done
done
exit "$hit"
