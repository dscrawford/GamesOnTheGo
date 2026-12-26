# Orpheus's first-run CHD -> ISO, run with a fake chdman and 7zz: a failed unpack
# (a full disk, the wrong disc) must exit, say so and leave nothing behind.
{ pkgs }:
let
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs;
    inherit (pkgs) lib;
  };
  # chdman fails while $FAKE_FAIL is set and counts its runs in $FAKE_RUNS.
  chdman = pkgs.writeShellScript "chdman" ''
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error writing file (out of space)" >&2
      exit 1
    fi
    echo iso >"$out"
  '';
  # 7zz lists the USA ELF unless $FAKE_EU says the disc is another region's.
  sevenZip = pkgs.writeShellScript "7zz" ''
    [ -n "''${FAKE_EU:-}" ] && exit 0
    echo "2008-01-01 00:00:00 ....A      9096860      9096860  SLUS_216.21"
  '';
  env = helpers.orpheusPort {
    emulator = null;
    chdman = "${chdman}";
    sevenZip = "${sevenZip}";
  };
  # Prints what the game would be started with.
  launch = pkgs.writeText "orpheus-prelaunch.sh" (
    env.preLaunch
    + ''
      echo "$P4PC_ISO|$RECOMPLAUNCHER_DATA|$P4PC_SAVE_DIR|$P4PC_FULLSCREEN|$P4PC_UPDATE_CHECK|$RECOMPLAUNCHER|$PWD"
    ''
  );
in
pkgs.runCommand "check-orpheus-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) >"$TMPDIR/out" 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack Persona 3 FES" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_EU=1 run; then echo "a disc without the USA ELF launched"; exit 1; fi
  [ ! -e "$state/assets" ] || { echo "the wrong disc left assets/ behind"; exit 1; }

  mkdir -p "$state/user/save/mc0" && echo save >"$state/user/save/mc0/slot"
  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-orpheus")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -s "$state/assets/disc.iso" ] || { echo "no ISO kept"; exit 1; }
  [ "$(cat "$state/user/save/mc0/slot")" = save ] || { echo "the save was touched"; exit 1; }
  want="$state/assets/disc.iso|$state/user|$state/user/save|0|0|1|$state/user"
  [ "$(cat "$TMPDIR/out")" = "$want" ] || { cat "$TMPDIR/out"; echo "wrong launch environment"; exit 1; }

  gotg_fullscreen=1 run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was unpacked again"; exit 1; }
  grep -q "|1|0|1|" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "full screen was not passed"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
