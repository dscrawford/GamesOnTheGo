# Foxhollow loads, and its launch plays the Dolphin card. No disc here, so the
# port is checked for unresolved libraries and the preLaunch run on a scratch save set.
{ pkgs, packages }:
let
  env = packages.env-gamecube-usa_star_fox_adventures_rev1-pc;
  game = import ../../src/client/env/games/gamecube/usa.star_fox_adventures_rev1.pc.nix {
    gotgPkgs.foxhollow = null;
  };
  port = packages.foxhollow;
in
pkgs.runCommand "check-star-fox-adventures-pc"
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

    missing="$(ldd ${port}/libexec/foxhollow 2>/dev/null | grep 'not found' || true)"
    [ -z "$missing" ] || fail "foxhollow: $missing"

    # The real binary has no --help and takes no options, only the disc; both
    # answers below come before it opens a window.
    if FOXHOLLOW_REV=1 ${port}/bin/foxhollow 2>err; then fail "ran with no disc"; fi
    grep -q '^usage: foxhollow <path-to-disc' err || fail "FOXHOLLOW_REV=1 refused: $(cat err)"
    if FOXHOLLOW_REV=2 ${port}/bin/foxhollow 2>err; then fail "took FOXHOLLOW_REV=2"; fi
    grep -q 'FOXHOLLOW_REV must be 0 or 1' err || fail "no revision check: $(cat err)"
    line="$(grep -m1 "exec ${port}/bin/foxhollow " "$(readlink -f ${env}/bin/gotg-play)")" || fail "no launch line"
    [ "$(echo "''${line#*bin/foxhollow }" | tr -d "'")" = '"$target" "$@"' ] ||
      fail "the launch passes more than the disc: $line"

    [ "$(jq -r .savesOf ${env}/share/gotg/saves.json)" = env-gamecube ] || fail "not the plain game's save set"
    [ "$(jq -r .identity ${env}/share/gotg/pads.json)" = xbox360 ] || fail "pads are not xbox360 clones"

    root="$TMPDIR/run"
    mkdir -p "$root/state" "$root/saves"
    (
      set -euo pipefail
      export saves_state="$root/saves" gotg_fullscreen=1 FOXHOLLOW_MULTIPLAYER=/elsewhere
      state="$root/state"
      source "$preLaunchPath"
      source "$preLaunchPath"
      [ "$FOXHOLLOW_REV" = 1 ] || fail "not the 1.1 code"
      [ "$FOXHOLLOW_FULLSCREEN" = 1 ] || fail "not full screen"
      [ "$FOXHOLLOW_USER_DIR" = "$state/foxhollow" ] || fail "user dir outside the state"
      [ -z "''${FOXHOLLOW_MULTIPLAYER+set}" ] || fail "multiplayer relay left set"
    ) || fail "preLaunch failed"
    [ "$(readlink -f "$root/state/foxhollow/USA")" = "$(readlink -f "$root/saves/data/dolphin-emu/GC/USA")" ] ||
      fail "the port's GCI folder is not Dolphin's"
    [ -d "$root/saves/data/dolphin-emu/GC/USA/Card A" ] || fail "no Card A"
    touch $out
  ''
