# burnout3-native's preLaunch: the person's own settings survive, GOTG's two
# keys are set once each, and a launch with no state refuses to run.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  env = helpers.burnout3Port { emulator = pkgs.hello; };
  launch = pkgs.writeText "burnout3-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-burnout3-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state
  ini=$state/user/pc_settings.ini
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail -c ". ${launch}; echo \"\$B3PORT_USER_DIR\"") >"$TMPDIR/out"; }

  gotg_fullscreen=-fullscreen; export gotg_fullscreen
  run || { echo "a first launch failed"; exit 1; }
  [ "$(cat "$TMPDIR/out")" = "$state/user" ] || { echo "B3PORT_USER_DIR is not the state's user dir"; exit 1; }
  grep -qx "fullscreen = true" "$ini" || { cat "$ini"; echo "no full screen from a sofa"; exit 1; }
  grep -qx "pause_unfocused = false" "$ini" || { echo "an unfocused game would hold"; exit 1; }

  printf 'version = 5\nfullscreen = true\nmsaa = 8\npause_unfocused = true\n' >"$ini"
  gotg_fullscreen=""
  run
  grep -qx "msaa = 8" "$ini" || { echo "the person's own setting was lost"; exit 1; }
  grep -qx "version = 5" "$ini" || { echo "the file's version was lost"; exit 1; }
  grep -qx "fullscreen = false" "$ini" || { echo "full screen at a desk"; exit 1; }
  [ "$(grep -c '^fullscreen' "$ini")" -eq 1 ] || { cat "$ini"; echo "a key written twice"; exit 1; }
  [ "$(grep -c '^pause_unfocused' "$ini")" -eq 1 ] || { cat "$ini"; echo "a key written twice"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu -c ". ${launch}") 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
