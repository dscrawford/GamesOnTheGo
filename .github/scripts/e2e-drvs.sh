#!/usr/bin/env bash
# The controller e2e's image and runner as derivations, for the commit in <dir>.
#
#   e2e-drvs.sh [dir]
set -euo pipefail

dir="$(cd "${1:-.}" && pwd)"
system="${SYSTEM:-x86_64-linux}"
rev="$(git -C "$dir" rev-parse HEAD)"
nix eval --json --option allow-import-from-derivation false --expr "
  let f = builtins.getFlake \"git+file://$dir?shallow=1&rev=$rev\"; in {
    image = f.packages.$system.controllers-image.drvPath;
    runner = f.apps.$system.controllers-cluster.program;
  }"
