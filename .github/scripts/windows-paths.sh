#!/usr/bin/env bash
# The paths the Windows job (windows.yml) tests, one per line (a directory
# ends in /): gotg.exe's crates, the server's half of what it fetches, the
# Windows Nix side and its checks, and the job itself.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/../.."
printf '%s\n' rust/windows/ nix/windows/ tests/windows/ src/gotg/ports.py src/gotg/service/routes_ports.py \
  .github/workflows/windows.yml .github/scripts/windows-paths.sh nix/checks/windows-*
