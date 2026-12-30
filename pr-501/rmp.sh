#!/usr/bin/env bash
# $1 repo, $2 rev, $3 out file: the mGBA remap the real GBA launcher writes at that rev.
set -euo pipefail
env=$(nix build --no-link --print-out-paths --max-jobs 2 --cores 4 "git+file://$1?rev=$2#env-gba")
t=$(mktemp -d)
printf '#!/bin/sh\ncp "$GOTG_RETROARCH_STATE/config/retroarch/remaps/mGBA/mGBA.rmp" "%s"\n' "$3" >"$t/ra"; chmod +x "$t/ra"
HOME=$t GOTG_RETROARCH_BIN=$t/ra GOTG_FULLSCREEN=0 GOTG_ENV_STATE=$t/state "$env/bin/gotg-play" /nowhere/game.gba >/dev/null 2>&1
