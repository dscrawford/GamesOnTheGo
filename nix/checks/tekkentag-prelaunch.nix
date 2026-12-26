# The Tekken Tag port's first-run unpack, run with a fake chdman and ttt: a
# failed unpack (a full disk, the wrong disc) must exit, say so and leave nothing.
{ pkgs }:
let
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs;
    inherit (pkgs) lib;
  };
  # Fails while $FAKE_FAIL is set, counts its extractions in $FAKE_RUNS, and
  # reports a DVD-mode CHD while $FAKE_DVD is set.
  chdman = pkgs.writeShellScript "chdman" ''
    if [ "$1" = info ]; then
      [ -n "''${FAKE_DVD:-}" ] && echo "Metadata:     Tag='DVD '  Index=0  Length=0 bytes"
      exit 0
    fi
    echo "$1" >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error writing file (out of space)" >&2
      exit 1
    fi
    echo image >"$out"
  '';
  # Refuses the disc while $FAKE_EU is set, as the port does another region's.
  fake = pkgs.writeTextDir "bin/ttt" ''
    #!${pkgs.runtimeShell}
    [ "$1" = --setup ] && [ "$2" = "$TTT_DISC" ] || { echo "bad call: $*" >&2; exit 9; }
    if [ -n "''${FAKE_EU:-}" ]; then
      echo "ttt: $2 boots SCES_500.01: it is not the USA release" >&2
      exit 4
    fi
    echo data >"$TTT_DATA"
  '';
  emulator = pkgs.runCommand "tekkentag-fake" { } ''
    cp -r ${fake} $out && chmod -R u+w $out && chmod +x $out/bin/ttt
  '';
  env = helpers.tekkentagPort {
    inherit emulator;
    chdman = "${chdman}";
  };
  launch = pkgs.writeText "tekkentag-prelaunch.sh" (
    env.preLaunch
    + ''
      printf '%s %s %s\n' "$TTT_DISC" "$TTT_FULLSCREEN" "$PWD" >"$TMPDIR/launched"
    ''
  );
in
pkgs.runCommand "check-tekkentag-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && gotg_fullscreen=--fullscreen ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack Tekken Tag" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_EU=1 run; then echo "a refused disc launched"; exit 1; fi
  grep -q "SCES_500.01" "$TMPDIR/err" || { echo "the port's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a refused disc left assets/ behind"; exit 1; }

  echo card >"$state/user/saves/card"
  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-tekkentag")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -s "$state/assets/ttt.dat" ] || { echo "no data file"; exit 1; }
  [ "$(cat "$TMPDIR/launched")" = "$state/assets/disc.cue 1 $state/user" ] || { cat "$TMPDIR/launched"; echo "wrong launch"; exit 1; }
  [ "$(cat "$state/user/saves/card")" = card ] || { echo "the save was touched"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was unpacked again"; exit 1; }

  rm -rf "$state/assets"
  FAKE_DVD=1 run || { cat "$TMPDIR/err"; echo "a DVD-mode CHD failed"; exit 1; }
  [ "$(tail -n1 "$FAKE_RUNS")" = extractdvd ] || { echo "a DVD-mode CHD was not read as one"; exit 1; }
  [ "$(cut -d' ' -f1 "$TMPDIR/launched")" = "$state/assets/disc.iso" ] || { echo "the .iso was not the disc"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
