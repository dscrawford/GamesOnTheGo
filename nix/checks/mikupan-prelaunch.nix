# MikuPan's first-run extract, run with a fake chdman and 7zz: a failed extract
# (a full disk, the wrong disc) must exit, say so and leave nothing behind, and
# mikupan.ini must point at the image without losing the player's settings.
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
  # The listing of a US disc, or of the European one under $FAKE_EU.
  sevenZip = pkgs.writeShellScript "7zz" ''
    elf=SLUS_203.88
    [ -n "''${FAKE_EU:-}" ] && elf=SLES_508.21
    printf '%s\n' "2001-10-01 00:00:00 ....A 1 1 SYSTEM.CNF" \
      "2001-10-01 00:00:00 ....A 1 1 $elf" \
      "2001-10-01 00:00:00 ....A 1 1 IMG_HD.BIN" \
      "2001-10-01 00:00:00 ....A 1 1 IMG_BD.BIN"
  '';
  env = helpers.mikupanPort {
    emulator = null;
    chdman = "${chdman}";
    sevenZip = "${sevenZip}";
  };
  launch = pkgs.writeText "mikupan-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-mikupan-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  export XDG_DATA_HOME=$state/data gotg_fullscreen=-fullscreen
  ini=$XDG_DATA_HOME/Mikompilation/MikuPan/mikupan.ini
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed extract launched the game"; exit 1; fi
  grep -q "could not extract Fatal Frame" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed extract left assets/ behind"; exit 1; }

  if FAKE_EU=1 run; then echo "a disc without the USA ELF launched"; exit 1; fi
  [ ! -e "$state/assets" ] || { echo "the wrong disc left assets/ behind"; exit 1; }

  mkdir -p "$(dirname "$ini")" "$XDG_DATA_HOME/Mikompilation/MikuPan/BASLUS-20388zero0"
  echo save >"$XDG_DATA_HOME/Mikompilation/MikuPan/BASLUS-20388zero0/BASLUS-20388zero0"
  printf '[renderer]\nis_fullscreen = 0\nvsync = 0\n\n[paths]\niso_path = /old.iso\n' >"$ini"
  run || { cat "$TMPDIR/err"; echo "a good extract failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-mikupan")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -s "$state/assets/disc.iso" ] || { echo "no disc image"; exit 1; }
  [ ! -e "$state/assets/listing" ] || { echo "the listing was kept"; exit 1; }
  [ "$(cat "$XDG_DATA_HOME/Mikompilation/MikuPan/BASLUS-20388zero0/BASLUS-20388zero0")" = save ] \
    || { echo "the save was touched"; exit 1; }
  grep -qx "iso_path = $state/assets/disc.iso" "$ini" || { cat "$ini"; echo "iso_path not set"; exit 1; }
  grep -qx "data_folder = $state/assets" "$ini" || { cat "$ini"; echo "data_folder not set"; exit 1; }
  grep -qx "is_fullscreen = 1" "$ini" || { cat "$ini"; echo "full screen not set"; exit 1; }
  grep -qx "vsync = 0" "$ini" || { echo "a setting of the player's was lost"; exit 1; }
  [ "$(grep -c '^\[paths\]' "$ini")" = 1 ] || { cat "$ini"; echo "a section was doubled"; exit 1; }
  [ "$(grep -c '^iso_path' "$ini")" = 1 ] || { cat "$ini"; echo "a key was doubled"; exit 1; }

  gotg_fullscreen="" run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was extracted again"; exit 1; }
  grep -qx "is_fullscreen = 0" "$ini" || { cat "$ini"; echo "windowed not set"; exit 1; }

  rm "$ini" && run
  grep -qx "iso_path = $state/assets/disc.iso" "$ini" || { cat "$ini"; echo "no ini made on a first run"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
