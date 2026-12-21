#!/usr/bin/env bash
# pads-golden.sh MANIFESTS OUT: every environment's bindings for a room of
# danstick clones, one file each (pads-golden.bats). gotg-pads and the daemon
# are stood in for, so only the writers are under test.
set -euo pipefail

manifests="$1" out="$2"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
clones="$here/fixtures/pads-golden-clones.json"
mkdir -p "$out"

# One environment, one room size, in a home of its own.
write_one() {
  local attr="$1" manifest="$2" players="$3" scratch="$4"
  (
    set -euo pipefail
    export HOME="$scratch/home" XDG_RUNTIME_DIR="$scratch/run" XDG_CONFIG_HOME="$scratch/xdg"
    export GOTG_CONFIG_DIR="$scratch/config" GOTG_STATE_DIR="$scratch/state"
    export GOTG_ROOTS_DIR="$scratch/state/roots" GOTG_ENV_STATE_DIR="$scratch/state/env"
    export GOTG_DANSTICK_RUNTIME="$scratch/run/danstick" GOTG_PADS="$scratch/gotg-pads"
    export NO_COLOR=1
    mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$GOTG_CONFIG_DIR" "$GOTG_DANSTICK_RUNTIME" \
      "$GOTG_ROOTS_DIR/$attr/share/gotg"

    jq 'del(.nativePort)' <<<"$manifest" >"$GOTG_ROOTS_DIR/$attr/share/gotg/pads.json"
    [[ "$(jq -r '.nativePort // false' <<<"$manifest")" != true ]] ||
      touch "$GOTG_ROOTS_DIR/$attr/share/gotg/native-port"

    # Ryujinx has written its default, keyboard-only config by the second launch
    # (switch.nix runs it once first); danstick merges into that, never a void.
    if [[ "$(jq -r '.emulator // ""' <<<"$manifest")" == ryujinx ]]; then
      mkdir -p "$GOTG_ENV_STATE_DIR/$attr/config/Ryujinx"
      cp "$here/fixtures/pads-golden-ryujinx-config.json" "$GOTG_ENV_STATE_DIR/$attr/config/Ryujinx/Config.json"
    fi

    local room
    # gotg-pads reports SDL's joystick name, which SDL renames for a clone
    # mirroring a pad it knows, as on a Deck; danstick's mapping keeps
    # "danstick Player N", the gamepad name.
    room="$(jq -c --argjson n "$players" '.[:$n]' "$clones")"
    jq -c 'map(.name = "Xbox 360 Controller")' <<<"$room" >"$scratch/room.json"
    printf '#!%s\ncat <<'"'"'PADS'"'"'\n%s\nPADS\n' "$(command -v bash)" "$(cat "$scratch/room.json")" >"$GOTG_PADS"
    chmod +x "$GOTG_PADS"
    {
      printf "SDL_GAMECONTROLLERCONFIG='"
      jq -r '.[] | .sdl' <<<"$room"
      printf "'\nexport SDL_GAMECONTROLLERCONFIG\n"
    } >"$GOTG_DANSTICK_RUNTIME/env.sh"

    root="$(cd "$(dirname "$GOTG_BIN")/../share/gotg" 2>/dev/null && pwd)" ||
      root="$(cd "$(dirname "$GOTG_BIN")/.." && pwd)"
    export GOTG_ROOT="$root" GOTG_LIB="$root/lib" GOTG_DATA="$root/data"
    export GOTG_TEMPLATES="$root/templates" GOTG_ENV_DIR="$root/env"
    # shellcheck source=/dev/null
    source "$GOTG_LIB/all.sh"

    pads_configure "$attr" 2>"$scratch/log" || echo "pads_configure exited $?" >>"$scratch/log"

    echo "### $players player(s)"
    echo "## log"
    sed "s|$scratch|<tmp>|g" "$scratch/log"
    local file
    while IFS= read -r file; do
      echo "## ${file#"$scratch/"}"
      sed "s|$scratch|<tmp>|g" "$file"
    done < <(find "$scratch" -type f ! -path "$scratch/state/roots/*" ! -path "$scratch/run/*" \
      ! -name gotg-pads ! -name room.json ! -path "$scratch/log" | LC_ALL=C sort)
  )
}

for attr in $(jq -r 'keys[]' "$manifests"); do
  manifest="$(jq -c --arg a "$attr" '.[$a]' "$manifests")"
  {
    echo "# $attr $manifest"
    for players in 1 4; do
      scratch="$(mktemp -d)"
      write_one "$attr" "$manifest" "$players" "$scratch"
      rm -rf "$scratch"
    done
  } >"$out/$attr.txt"
done
