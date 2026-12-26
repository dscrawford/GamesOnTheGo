# RampageRE's first-run unpack, run with a fake chdman and 7zz: a failed unpack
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
  # 7zz extracts only the names asked for that the disc has (none of $FAKE_EU's ELF).
  sevenZip = pkgs.writeShellScript "7zz" ''
    for a; do case "$a" in -o*) out="''${a#-o}" ;; esac; done
    for f in RAMPAGE.VOL SYSTEM.CNF SLUS_213.23; do
      [ -n "''${FAKE_EU:-}" ] && [ "$f" = SLUS_213.23 ] && continue
      echo data >"$out/$f"
    done
  '';
  env = helpers.rampagerePort {
    emulator = null;
    chdman = "${chdman}";
    sevenZip = "${sevenZip}";
  };
  launch = pkgs.writeText "rampagere-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-rampagere-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack Rampage" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_EU=1 run; then echo "a disc without the USA ELF launched"; exit 1; fi
  [ ! -e "$state/assets" ] || { echo "the wrong disc left assets/ behind"; exit 1; }

  mkdir -p "$state/user" && echo save >"$state/user/rampage_profile.bin"
  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-rampagere")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -s "$state/assets/RAMPAGE.VOL" ] || { echo "no RAMPAGE.VOL"; exit 1; }
  [ ! -e "$state/assets/iso" ] || { echo "the ISO was kept"; exit 1; }
  [ "$(cat "$state/user/rampage_profile.bin")" = save ] || { echo "the save was touched"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was unpacked again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
