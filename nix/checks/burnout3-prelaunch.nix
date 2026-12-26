# burnout3-native's preLaunch: the person's own settings survive, GOTG's two
# keys are set once each, and a launch with no state refuses to run. Then the
# real game through the built launcher, on blank CD and DVD CHDs.
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  env = helpers.burnout3Port { emulator = pkgs.hello; };
  launch = pkgs.writeText "burnout3-prelaunch.sh" env.preLaunch;
  real = packages.env-ps2-usa_burnout_3_takedown-pc;
  blank =
    mode:
    pkgs.runCommand "blank-${mode}.chd" { nativeBuildInputs = [ pkgs.mame-tools ]; } ''
      # The CD as PS2 CDs are dumped: raw MODE2/2352 sectors (chdman: MODE2_RAW).
      if [ ${mode} = cd ]; then
        head -c $((2352 * 2048)) /dev/zero >blank.bin
        printf 'FILE "blank.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >blank.cue
        chdman createcd -i blank.cue -o $out
        chdman info -i $out | grep -q "TYPE:MODE2_RAW"
      else
        head -c 4194304 /dev/zero >blank.iso
        chdman createdvd -i blank.iso -o $out
        chdman info -i $out | grep -q "Tag='DVD '"
      fi
    '';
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

  # The real launcher and game, as `gotg play` starts them, on CD and DVD CHDs
  # with no game in them: past the arguments to refusing the disc.
  unset gotg_fullscreen
  export HOME=$TMPDIR/home
  for mode in cd dvd; do
    case $mode in
      cd) chd=${blank "cd"} ;;
      dvd) chd=${blank "dvd"} ;;
    esac
    for fs in 0:false 1:true; do
      s=$TMPDIR/real-$mode-''${fs%%:*}
      if GOTG_FULLSCREEN=''${fs%%:*} GOTG_ENV_STATE=$s ${real}/bin/gotg-play "$chd" >"$TMPDIR/out" 2>&1; then
        cat "$TMPDIR/out"; echo "$mode/$fs: a blank disc played"; exit 1
      fi
      grep -q "native_play --game $chd\$" "$TMPDIR/out" && grep -q "data folder $s/user (given: B3PORT_USER_DIR)" "$TMPDIR/out" ||
        { cat "$TMPDIR/out"; echo "$mode/$fs: not started as the env says"; exit 1; }
      grep -q "wrong game data: There is no game program (SLUS_210.50) in $chd" "$TMPDIR/out" ||
        { cat "$TMPDIR/out"; echo "$mode/$fs: never got to the disc"; exit 1; }
      ! grep -qE 'unknown option|needed$' "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "$mode/$fs: its arguments were refused"; exit 1; }
      grep -qx "fullscreen = ''${fs#*:}" "$s/user/pc_settings.ini" || { cat "$s/user/pc_settings.ini"; echo "$mode/$fs: wrong full screen"; exit 1; }
    done
  done
  touch $out
''
