# fepor-recomp as the launcher runs it. No disc and no GPU here: the real
# binary gets the env's exact argv on a blank GFEE01 RVZ and must say it used
# that data folder and opened that disc; the preLaunch runs for both window modes.
{ pkgs, packages }:
let
  port = packages.fepor-recomp;
  game = import ../../src/client/env/games/gamecube/usa.fire_emblem_path_of_radiance.pc.nix {
    inherit pkgs;
    gotgPkgs.fepor-recomp = port;
  };
in
pkgs.runCommand "check-fepor-recomp"
  {
    nativeBuildInputs = [
      pkgs.glibc.bin
      pkgs.python3
      pkgs.dolphin-emu
      pkgs.yq-go
    ];
    preLaunch = game.preLaunch;
    passAsFile = [ "preLaunch" ];
  }
  ''
    fail() { echo "FAIL: $*" >&2; exit 1; }
    export HOME=$TMPDIR

    missing="$(ldd ${port}/bin/.fepor-game-wrapped | grep 'not found' || true)"
    [ -z "$missing" ] || fail "$missing"

    python3 -I -c '
    import struct, sys
    d = bytearray(4 << 20)
    d[0:6] = b"GFEE01"
    d[0x1C:0x20] = struct.pack(">I", 0xC2339F3D)
    open(sys.argv[1], "wb").write(d)' "$TMPDIR/blank.iso"
    dolphin-tool convert -f rvz -b 131072 -c zstd -l 5 -i "$TMPDIR/blank.iso" -o "$TMPDIR/game.rvz"

    # $1: gotg_fullscreen; $2: what video.fullscreen must be.
    probe() {
      root="$TMPDIR/probe$2"
      mkdir -p "$root"
      (
        set -euo pipefail
        state="$root" gotg_fullscreen="$1"
        source "$preLaunchPath"
        source "$preLaunchPath"
      ) || fail "$2: preLaunch failed"
      s="$root/data/settings.toml"
      [ "$(yq -p toml '.video.fullscreen' "$s")" = "$2" ] || fail "$2: $(cat "$s")"
      [ "$(yq -p toml '.presence.enabled' "$s")" = false ] || fail "presence left on"
      [ "$(yq -p toml '.input.ignore_when_unfocused' "$s")" = false ] || fail "pads deaf without focus"
      [ -f "$root/assets/.gotg-derived" ] || fail "no uninstall marker"
      [ "$(readlink "$root/data/logs")" = "$root/assets/logs" ] || fail "logs are in the save tree"
    }
    probe --fullscreen true
    probe "" false

    # The player's own settings stay; an unreadable file is started again.
    s="$TMPDIR/probefalse/data/settings.toml"
    yq -p toml -o toml -i '.video.resolution = 3' "$s"
    (state="$TMPDIR/probefalse" gotg_fullscreen=""; source "$preLaunchPath") || fail "rerun failed"
    [ "$(yq -p toml '.video.resolution' "$s")" = 3 ] || fail "the player's resolution was dropped"
    echo '[video' >"$s"
    (state="$TMPDIR/probefalse" gotg_fullscreen=""; source "$preLaunchPath") || fail "a broken settings.toml stopped the launch"
    [ "$(yq -p toml '.video.fullscreen' "$s")" = false ] || fail "broken settings.toml not replaced"

    # The launcher's argv with {state} and {target} filled in; the blank disc
    # stops it after it has opened the RVZ, before any window.
    state=$TMPDIR/probefalse
    args=(${toString (map (a: "'${a}'") game.args)})
    args=("''${args[@]//\{state\}/$state}")
    args=("''${args[@]//\{target\}/$TMPDIR/game.rvz}")
    FEPOR_HEADLESS=1 timeout -k 2 60 ${port}/bin/fepor-game "''${args[@]}" >run.log 2>&1 || true
    grep -qF "data folder $state/data" run.log || fail "--data not honoured: $(head -20 run.log)"
    grep -qF "disc: opening $TMPDIR/game.rvz" run.log || fail "--game not honoured: $(head -20 run.log)"
    grep -qF "FST: missing root directory" run.log || fail "the RVZ was not read: $(head -20 run.log)"
    [ -f "$state/assets/logs/fepor-game.log" ] || fail "the game's log is not under assets"

    # A first launch hands the game a formatted card, not the unformatted one
    # fepor-game makes (the game calls it corrupted and asks to format), and
    # a card is never replaced.
    for root in "$TMPDIR/probetrue" "$state"; do
      card=$root/data/memcards/MemoryCardA.USA.raw
      ${port}/bin/fepor-recomp card-info "$card" >info || fail "card-info: $(cat info)"
      grep -qx "16 Mbit (251 blocks), formatted" info || fail "the card is not formatted: $(cat info)"
    done
    echo mine >"$card"
    (state=$state gotg_fullscreen=""; source "$preLaunchPath") || fail "rerun failed"
    [ "$(cat "$card")" = mine ] || fail "an existing card was replaced"
    touch $out
  ''
