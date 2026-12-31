#!/usr/bin/env bash
# usage: capture.sh <repo> <ge-name> <drm-dir> <smi-free|none>: what a Darner launch hands Darner, from the repo's real preLaunch.
set -euo pipefail
repo=$1 ge=$2 drm=$3 free=$4
envnix=$(nix eval --json --impure --expr "(import $repo/src/client/env/games/xboxseries/world.grand_theft_auto_vi.darner.nix { base.env.PROTONPATH = \"$ge\"; gotgPkgs = {larp = \"/nix/store/…-larp\";}; helpers = {}; }).env" )
pl=$(nix eval --raw --impure --expr "(import $repo/src/client/env/games/xboxseries/world.grand_theft_auto_vi.darner.nix { base.env.PROTONPATH = \"$ge\"; gotgPkgs = {}; helpers = {}; }).preLaunch")
exports=$(nix run nixpkgs#jq -- -r 'to_entries[]|select(.key|test("UPSCALER$|REFLEX|PROTONPATH"))|"export \(.key)=\(.value|@sh)"' <<<"$envnix")
t=$(mktemp -d); smi=$t/smi
if [ "$free" = none ]; then printf '#!/bin/sh\nexit 9\n' >$smi; else printf '#!/bin/sh\necho %s\n' "$free" >$smi; fi; chmod +x $smi
env -i PATH="$PATH" HOME=/workspace/viz/home TMPDIR=$t DARNER_DATA_DIR=$t/d saves_state=$t/s GOTG_NVIDIA_SMI=$smi GOTG_DRM_DIR=$drm \
  bash -euo pipefail -c "$exports
$pl"'
printf "Proton:          %s\n" "$PROTONPATH"
printf "Upscaler:        %s\n" "${DARNER_UPSCALER:-}"
printf "Reflex:          %s\n" "${DARNER_REFLEX:-(not set)}"
printf "Memory limit:    %s\n" "${DARNER_CARD_BUDGET_MB:-(none: Darner guesses)}"' 2>&1 | grep -v "^darner: video memory"
