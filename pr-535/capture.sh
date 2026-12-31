#!/usr/bin/env bash
# <client dir>: the environment a game exec'd under Steam gets, with two 360 clones published.
set -uo pipefail
lib="$1/lib"
t=$(mktemp -d)
mkdir -p "$t/rt" "$t/bin"
cat >"$t/rt/env.sh" <<'V'
SDL_GAMECONTROLLERCONFIG='0300724d5e0400008e02000001000000,danstick Player 1,a:b0,
0300324c5e0400008e02000002000000,danstick Player 2,a:b0,'
export SDL_GAMECONTROLLERCONFIG
V
printf '#!/bin/sh\nwhile [ "$1" != -- ]; do shift; done; shift; exec "$@"\n' >"$t/bin/danstick-rs"; chmod +x "$t/bin/danstick-rs"
echo '$ SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1 SteamVirtualGamepadInfo=… gotg play  (from Steam)'
env SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1 SteamVirtualGamepadInfo=/tmp/vgp \
  SDL_GAMECONTROLLER_IGNORE_DEVICES=0x28de/0x1205 GOTG_DANSTICK_RUNTIME="$t/rt" GOTG_DANSTICK_RS="$t/bin/danstick-rs" \
  bash -c 'warn(){ :; }; log(){ :; }; source "'"$lib"'/danstick.sh"; danstick_clear_steam_env
    danstick_exec sh -c "for v in SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD SteamVirtualGamepadInfo SDL_GAMECONTROLLER_IGNORE_DEVICES PROTON_DISABLE_HIDRAW; do eval echo \"  game sees \$v=\\\${\$v-(unset)}\"; done"'
