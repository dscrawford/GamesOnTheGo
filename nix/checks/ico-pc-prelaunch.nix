# ico-pc's first-run copy, run with a fake game: a failed or wrong-disc copy must
# exit, say why and leave nothing; a good one lands in assets/, linked back.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  # Copies $FAKE_ARCHIVE (else fails while $FAKE_FAIL is set), then exits 1 as
  # the real one does with no display; counts its runs in $FAKE_RUNS.
  fake = pkgs.runCommand "ico-pc-fake" { version = "0.0.1"; } ''
    mkdir -p $out/bin
    cat >$out/bin/ico-pc <<'EOF'
    #!${pkgs.runtimeShell}
    echo run >>"$FAKE_RUNS"
    [ -z "''${DISPLAY:-}" ] || { echo "the copy ran with a display" >&2; exit 3; }
    pref="$XDG_DATA_HOME/ico-pc/ico-pc"
    mkdir -p "$pref/logs"
    echo "[video]" >"$pref/config.toml"
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "ico_pc: first run: Cannot read the disc image ($*)." >&2
      exit 1
    fi
    echo data >"$pref/''${FAKE_ARCHIVE:-ico-ntsc.o2r}"
    echo "ico_pc: video: No display could be opened" >&2
    exit 1
    EOF
    chmod +x $out/bin/ico-pc
  '';
  env = helpers.icoPcPort {
    emulator = fake;
    archive = "ico-ntsc.o2r";
  };
  launch = pkgs.writeText "ico-pc-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-ico-pc-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  export XDG_DATA_HOME=$state/data DISPLAY=:9 gotg_fullscreen=""
  user=$XDG_DATA_HOME/ico-pc/ico-pc
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed copy launched the game"; exit 1; fi
  grep -q "could not copy ICO" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "Cannot read the disc image" "$TMPDIR/err" || { echo "the game's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed copy left assets/ behind"; exit 1; }

  if FAKE_ARCHIVE=ico.o2r run; then echo "a European disc passed as the US one"; exit 1; fi
  [ ! -e "$state/assets" ] || { echo "a wrong disc left assets/ behind"; exit 1; }

  run || { cat "$TMPDIR/err"; echo "a good copy failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-ico-pc")" = ico-ntsc.o2r ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ ! -e "$state/assets/stage" ] || { echo "the staging copy was kept"; exit 1; }
  [ -L "$user/ico-ntsc.o2r" ] && [ "$(cat "$user/ico-ntsc.o2r")" = data ] ||
    { echo "the archive is not linked into the pref dir"; exit 1; }
  grep -qx 'window_mode = "windowed"' "$user/config.toml" || { cat "$user/config.toml"; echo "no window mode"; exit 1; }

  mkdir -p "$user/memcard"; touch "$user/memcard/save"
  printf '[audio]\nvolume = 5\n[video]\nwindow_mode = "windowed"\nvsync = true\n[game]\n' >"$user/config.toml"
  gotg_fullscreen=1 run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was made again"; exit 1; }
  [ "$(grep -c window_mode "$user/config.toml")" -eq 1 ] && grep -qx 'window_mode = "fullscreen"' "$user/config.toml" &&
    grep -qx 'vsync = true' "$user/config.toml" && grep -qx 'volume = 5' "$user/config.toml" ||
    { cat "$user/config.toml"; echo "window_mode not set in place"; exit 1; }

  # The game copied again by itself: a plain file over the link is adopted.
  rm "$user/ico-ntsc.o2r"; echo fresh >"$user/ico-ntsc.o2r"
  run
  [ -L "$user/ico-ntsc.o2r" ] && [ "$(cat "$state/assets/ico-ntsc.o2r")" = fresh ] || { echo "a fresh copy was not adopted"; exit 1; }
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "an adopted copy was made again"; exit 1; }
  [ -f "$user/memcard/save" ] || { echo "a save was lost"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
