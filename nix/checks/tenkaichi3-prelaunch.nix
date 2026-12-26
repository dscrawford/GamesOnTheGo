# Tenkaichi3Decomp's first-run unpack, run with a fake chdman and setup: a failed
# unpack (a full disk, the wrong disc) must exit, say so and leave nothing behind.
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
  # Upstream's setup unpacks beside itself and marks gamedata/.installed; with
  # $FAKE_EU it refuses the disc, having written part of the data.
  fake = pkgs.runCommand "tenkaichi3-fake" { } ''
    share=$out/share/tenkaichi3
    mkdir -p $share/fonts $share/tbo $share/translations $share/mods
    touch $share/Tenkaichi3Decomp $share/Tenkaichi3Decomp.dat $share/Tenkaichi3Decomp.mem
    cat >$share/Tenkaichi3Decomp-setup <<'EOF'
    #!${pkgs.runtimeShell}
    here="$(dirname "$(readlink -f "$0")")"
    mkdir -p "$here/gamedata/disc"
    echo data >"$here/gamedata/disc/SLUS_216.78"
    if [ -n "''${FAKE_EU:-}" ]; then
      echo "@stopped The port needs the unmodified USA release (SLUS-21678)"
      exit 1
    fi
    touch "$here/gamedata/.installed"
    echo "@done"
    EOF
    chmod +x $share/Tenkaichi3Decomp-setup
  '';
  env = helpers.tenkaichi3Port {
    emulator = fake;
    chdman = "${chdman}";
  };
  launch = pkgs.writeText "tenkaichi3-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-tenkaichi3-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs gotg_fullscreen=--fullscreen
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail -c ". ${launch}; env") >"$TMPDIR/env" 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack Budokai Tenkaichi 3" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_EU=1 run; then echo "a refused disc launched the game"; exit 1; fi
  grep -q "SLUS-21678" "$TMPDIR/err" || { echo "the setup's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "the wrong disc left assets/ behind"; exit 1; }

  mkdir -p "$state/user/saves" && echo save >"$state/user/saves/card"
  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-tenkaichi3")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -f "$state/assets/gamedata/disc/SLUS_216.78" ] || { echo "no game data"; exit 1; }
  [ ! -e "$state/assets/iso" ] || { echo "the ISO was kept"; exit 1; }
  [ ! -e "$state/assets/setup" ] || { echo "the setup's copy was kept"; exit 1; }
  [ "$(cat "$state/user/saves/card")" = save ] || { echo "the save was touched"; exit 1; }
  grep -qx "BT3_DATA=$state/assets/gamedata" "$TMPDIR/env" || { echo "BT3_DATA not set"; exit 1; }
  grep -qx "BT3_UPDATE_CHECK=0" "$TMPDIR/env" || { echo "the update check is on"; exit 1; }
  grep -qx "BT3_FULLSCREEN=1" "$TMPDIR/env" || { echo "full screen not passed on"; exit 1; }
  grep -qx "PWD=$state/user" "$TMPDIR/env" || { echo "not started in user/"; exit 1; }
  [ -L "$state/user/tbo" ] || { echo "no tbo/ in user/"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was unpacked again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
