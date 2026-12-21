#!/usr/bin/env bash
# Exit 0 when a changed path (one per line on stdin) is one CLAUDE.md says
# needs the controller e2e: the controller rule, danstick's pin (flake.lock),
# the overlay's seating and rebind, and the suite itself.
set -euo pipefail

hit=1
while IFS= read -r path; do
  case "$path" in
    src/ui/gotg_ui/pads.py | src/ui/gotg_ui/clones.py | src/ui/gotg_ui/keys.py | \
      src/ui/gotg_ui/hush.py | src/ui/gotg_ui/danstick.py | \
      src/client/lib/danstick.sh | \
      rust/crates/gotg-killswitch/src/seating.rs | rust/crates/gotg-killswitch/src/rebind.rs | \
      flake.lock | \
      tests/e2e/* | k8s/controllers/* | .github/workflows/e2e.yml)
      echo "needs the e2e: $path"
      hit=0
      ;;
  esac
done
exit "$hit"
