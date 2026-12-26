# NuWorld's first-run import, run with a fake chdman and NuWorld: a failed import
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
  # Refuses $FAKE_WRONG's disc the way NuWorld does, after a partial copy.
  fake = pkgs.writeShellScriptBin "NuWorld" ''
    while [ $# -gt 0 ]; do [ "$1" = --data-dir ] && root="$2"; shift; done
    mkdir -p "$root/disc.partial"
    if [ -n "''${FAKE_WRONG:-}" ]; then
      echo "CrashWOC: NuWorld: import failed: not a disc NuWorld knows" >&2
      exit 1
    fi
    mv "$root/disc.partial" "$root/disc"
    echo "nuworld-disc 1" >"$root/disc/.nuworld-disc"
  '';
  env = helpers.crashwocPort {
    emulator = fake;
    chdman = "${chdman}";
  };
  launch = pkgs.writeText "crashwoc-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-crashwoc-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }
  toml=$state/user/settings.toml

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not import Crash" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_WRONG=1 run; then echo "a disc NuWorld refused launched"; exit 1; fi
  grep -q "not a disc NuWorld knows" "$TMPDIR/err" || { echo "NuWorld's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "the wrong disc left assets/ behind"; exit 1; }

  mkdir -p "$state/user/saves" && echo save >"$state/user/saves/slot01.sav"
  run || { cat "$TMPDIR/err"; echo "a good import failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-crashwoc")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -f "$state/user/disc/.nuworld-disc" ] || { echo "the game cannot see the imported disc"; exit 1; }
  [ ! -e "$state/assets/iso" ] || { echo "the ISO was kept"; exit 1; }
  [ "$(cat "$state/user/saves/slot01.sav")" = save ] || { echo "the save was touched"; exit 1; }
  grep -qx 'window = "windowed"' "$toml" || { cat "$toml"; echo "no window mode written"; exit 1; }

  printf 'version = 2\n\n[video]\nfog = 40\nwindow = "fullscreen"\n\n[audio]\nmaster_volume = 50\n' >"$toml"
  gotg_fullscreen=x run
  [ "$(grep -c '^window' "$toml")" -eq 1 ] || { cat "$toml"; echo "window written twice"; exit 1; }
  grep -qx 'window = "borderless"' "$toml" || { cat "$toml"; echo "full screen not written"; exit 1; }
  grep -qx 'master_volume = 50' "$toml" || { echo "another setting was lost"; exit 1; }
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was imported again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
