# GTA VI on Darner: controllers only by default; the player's own values win.
{ pkgs }:
let
  game = import ../../src/client/env/games/xboxseries/world.grand_theft_auto_vi.darner.nix {
    base.env.PROTONPATH = "/nonexistent/proton";
    gotgPkgs = { };
    helpers = { };
  };
  launch = pkgs.writeText "darner-prelaunch.sh" game.preLaunch;
in
pkgs.runCommand "check-darner-pc-controls" { } ''
  set -u
  export DARNER_DATA_DIR=$TMPDIR/darner/data saves_state=$TMPDIR/saves
  export PROTONPATH=/nonexistent/proton HOME=$TMPDIR/home GOTG_DRM_DIR=$TMPDIR/no-drm
  fail() { echo "FAIL: $*" >&2; exit 1; }
  # What the game would be started with: the preLaunch's exports, read back.
  seen() {
    ${pkgs.bash}/bin/bash -euo pipefail -c \
      '. "$1"; printf "%s %s" "$DARNER_PC_CONTROLS" "$DARNER_MNK"' _ ${launch} \
      || fail "the preLaunch failed"
  }

  unset DARNER_PC_CONTROLS DARNER_MNK
  [ "$(seen)" = "darner 0" ] || fail "defaults: $(seen)"
  # Twice: nothing it made the first time changes the second.
  [ "$(seen)" = "darner 0" ] || fail "second launch: $(seen)"

  # A keyboard player's own values win.
  [ "$(DARNER_PC_CONTROLS=truekeys seen)" = "truekeys 0" ] || fail "PC_CONTROLS override: $(DARNER_PC_CONTROLS=truekeys seen)"
  [ "$(DARNER_MNK=1 seen)" = "darner 1" ] || fail "MNK override: $(DARNER_MNK=1 seen)"

  # Nothing of TrueKeys' is written: its own file is Darner's.
  [ ! -e "$TMPDIR/darner/truekeys.ini" ] || fail "a truekeys.ini was made"
  touch $out
''
