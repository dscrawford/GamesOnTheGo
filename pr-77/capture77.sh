#!/usr/bin/env bash
# capture77.sh <repo> <rev> <out>: what a launch tells SDL, from danstick.sh at <rev>.
set -uo pipefail
repo=$1 rev=$2 out=$3
fn="$(git -C "$repo" show "$rev:src/client/lib/danstick.sh" | sed -n '/^danstick_clear_steam_env()/,/^}/p')"
mkdir -p "$(dirname "$out")"; touch /tmp/udev-control
{
  for where in "a pod (no /run/udev/control)|/nonexistent/udev/control" "a desktop (udevd running)|/tmp/udev-control"; do
    echo "\$ # gotg play, in ${where%%|*}"
    echo "\$ SDL_JOYSTICK_DISABLE_UDEV=1 gotg play ...   # #74 set it for the picker"
    bash -c "$fn"'
export SDL_JOYSTICK_DISABLE_UDEV=1 GOTG_UDEV_CONTROL="$1"; danstick_clear_steam_env
echo "game sees SDL_JOYSTICK_DISABLE_UDEV=$SDL_JOYSTICK_DISABLE_UDEV"' _ "${where#*|}"
    echo
  done
} >"$out"
