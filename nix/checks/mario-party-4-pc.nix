# Party Board loads, and its launch plays the Dolphin card. No disc here, so
# the port is checked for unresolved libraries and the preLaunch is run on a
# scratch save set for each card Dolphin may have written.
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_mario_party_4_rev1-pc;
  game = import ../../src/client/env/games/gamecube/usa.mario_party_4_rev1.pc.nix {
    inherit pkgs;
    gotgPkgs.partyboard = null;
  };
  port = packages.partyboard;
in
pkgs.runCommand "check-mario-party-4-pc"
  {
    nativeBuildInputs = [
      pkgs.jq
      pkgs.glibc.bin
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }

    for so in ${port}/share/partyboard/bin/partyboard ${port}/share/partyboard/lib/*.so; do
      missing="$(ldd "$so" 2>/dev/null | grep 'not found' || true)"
      [ -z "$missing" ] || fail "$so: $missing"
    done

    [ "$(jq -r .savesOf ${env}/share/gotg/saves.json)" = env-gamecube ] || fail "not the plain game's save set"
    [ "$(jq -r .identity ${env}/share/gotg/pads.json)" = xbox360 ] || fail "pads are not xbox360 clones"
    [ "$(jq -r '.emulator // empty' ${env}/share/gotg/pads.json)" = "" ] || fail "writes Dolphin bindings"
    grep -q -- '--disc-image' "$(readlink -f ${env}/bin/gotg-play)" || fail "no --disc-image"

    # A 360 clone as danstick exec hands it over, and another pad, which keeps its own.
    pads_in='0300724d5e0400008e02000001000000,danstick Player 1,a:b0,leftshoulder:b4,rightshoulder:b5,lefttrigger:+a2,righttrigger:+a5,leftx:a0,platform:Linux,
030000005e0400008e02000010010000,Xbox 360 Controller,leftshoulder:b4,lefttrigger:a2,'
    pads_out='0300724d5e0400008e02000001000000,danstick Player 1,a:b0,lefttrigger:b4,righttrigger:b5,leftshoulder:+a2,rightshoulder:+a5,leftx:a0,platform:Linux,
030000005e0400008e02000010010000,Xbox 360 Controller,leftshoulder:b4,lefttrigger:a2,'

    # $1: what Dolphin wrote; $2: the card type config.json must name.
    probe() {
      root="$TMPDIR/$1"
      mkdir -p "$root/state" "$root/saves/data/dolphin-emu/GC"
      case "$1" in
        raw) echo card >"$root/saves/data/dolphin-emu/GC/MemoryCardA.USA.raw" ;;
        gci) mkdir -p "$root/saves/data/dolphin-emu/GC/USA/Card A" ;;
      esac
      (
        set -euo pipefail
        export XDG_DATA_HOME="$root/state/data" saves_state="$root/saves" gotg_fullscreen=1 SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1
        state="$root/state"
        export SDL_GAMECONTROLLERCONFIG="$pads_in"
        source "$preLaunchPath"
        source "$preLaunchPath"
        printf '%s' "$SDL_GAMECONTROLLERCONFIG" >"$root/pads"
      ) || fail "$1: preLaunch failed"
      [ "$(cat "$root/pads")" = "$pads_out" ] || fail "$1: clone mapping $(cat "$root/pads")"
      pb="$root/state/data/MarioPartyRD/Party Board"
      jq -e --argjson c "$2" '."backend.cardFileType" == $c and ."video.enableFullscreen"
        and ."backend.skipPreLaunchUI" and ."backend.wasPresetChosen"
        and (."backend.checkForUpdates" | not)
        and (."backend.enableCrashReporting" | not)
        and (."game.allowBackgroundInput" | not)' "$pb/config.json" >/dev/null ||
        fail "$1: config.json $(cat "$pb/config.json")"
    }
    probe raw 0
    [ "$(cat "$TMPDIR/raw/state/data/MarioPartyRD/Party Board/MemoryCardA.USA.raw")" = card ] ||
      fail "raw: the port does not read Dolphin's card"
    for kind in gci none; do
      probe $kind 1
      [ "$(readlink -f "$TMPDIR/$kind/state/data/MarioPartyRD/Party Board/USA")" = \
        "$(readlink -f "$TMPDIR/$kind/saves/data/dolphin-emu/GC/USA")" ] ||
        fail "$kind: the port's GCI folder is not Dolphin's"
    done
    touch $out
  ''
