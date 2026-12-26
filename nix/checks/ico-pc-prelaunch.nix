# ico-pc's first-run copy. With a fake game: a failed, wrong-disc or
# non-zero-exit copy must exit, say why and leave nothing; a good one lands in
# assets/, linked back. With the real game, through the built launcher, on CD
# and DVD CHDs with no game in them: the copy and the launch must both get past
# the arguments to refusing the disc.
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  # Copies $FAKE_ARCHIVE (else fails while $FAKE_FAIL is set), then exits
  # $FAKE_RC (0, as the real one does under --ticks 0); counts its runs.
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
    echo "ico_pc: error: the tables did not load" >&2
    exit "''${FAKE_RC:-0}"
    EOF
    chmod +x $out/bin/ico-pc
  '';
  env = helpers.icoPcPort {
    emulator = fake;
    archive = "ico-ntsc.o2r";
  };
  launch = pkgs.writeText "ico-pc-prelaunch.sh" env.preLaunch;
  real = packages.env-ps2-usa_ico-pc;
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

  # An archive on disk is not enough: the game must also say it is done.
  if FAKE_RC=1 run; then echo "a copy that exited 1 was trusted"; exit 1; fi
  grep -q "exited 1" "$TMPDIR/err" && grep -q "tables did not load" "$TMPDIR/err" ||
    { cat "$TMPDIR/err"; echo "the exit status or its reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a non-zero copy left assets/ behind"; exit 1; }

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
  [ "$(wc -l <"$FAKE_RUNS")" -eq 4 ] || { echo "a stamped copy was made again"; exit 1; }
  [ "$(grep -c window_mode "$user/config.toml")" -eq 1 ] && grep -qx 'window_mode = "fullscreen"' "$user/config.toml" &&
    grep -qx 'vsync = true' "$user/config.toml" && grep -qx 'volume = 5' "$user/config.toml" ||
    { cat "$user/config.toml"; echo "window_mode not set in place"; exit 1; }

  # The game copied again by itself: a plain file over the link is adopted.
  rm "$user/ico-ntsc.o2r"; echo fresh >"$user/ico-ntsc.o2r"
  run
  [ -L "$user/ico-ntsc.o2r" ] && [ "$(cat "$state/assets/ico-ntsc.o2r")" = fresh ] || { echo "a fresh copy was not adopted"; exit 1; }
  [ "$(wc -l <"$FAKE_RUNS")" -eq 4 ] || { echo "an adopted copy was made again"; exit 1; }
  [ -f "$user/memcard/save" ] || { echo "a save was lost"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # The real launcher and game, as `gotg play` starts them: the first run's
  # copy, then (with an archive in place) the launch's own arguments.
  unset DISPLAY XDG_DATA_HOME gotg_fullscreen
  export HOME=$TMPDIR/home
  usage='unknown option|needs a value|wants a count|usage:'
  for mode in cd dvd; do
    case $mode in
      cd) chd=${blank "cd"} ;;
      dvd) chd=${blank "dvd"} ;;
    esac
    s=$TMPDIR/real-$mode
    if GOTG_ENV_STATE=$s ${real}/bin/gotg-play "$chd" >"$TMPDIR/out" 2>&1; then
      cat "$TMPDIR/out"; echo "$mode: a blank disc was copied"; exit 1
    fi
    grep -q "first run: Cannot read the disc image $chd" "$TMPDIR/out" && grep -q "ico-pc exited 1" "$TMPDIR/out" &&
      grep -q "could not copy ICO" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "$mode: the copy never got to the disc"; exit 1; }
    ! grep -qE "$usage" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "$mode: the copy's arguments were refused"; exit 1; }
    [ ! -e "$s/assets" ] || { echo "$mode: a refused disc left assets/ behind"; exit 1; }

    mkdir -p "$s/assets"; echo junk >"$s/assets/ico-ntsc.o2r"; echo ico-ntsc.o2r >"$s/assets/.gotg-ico-pc"
    # Both forms: full screen is the window_mode row, never an argument.
    for fs in 0:windowed 1:fullscreen; do
      if GOTG_FULLSCREEN=''${fs%%:*} GOTG_ENV_STATE=$s ${real}/bin/gotg-play "$chd" >"$TMPDIR/out" 2>&1; then
        cat "$TMPDIR/out"; echo "$mode/$fs: a blank disc launched"; exit 1
      fi
      grep -q "error: Cannot read the disc image $chd" "$TMPDIR/out" ||
        { cat "$TMPDIR/out"; echo "$mode/$fs: the launch never got to the disc"; exit 1; }
      ! grep -qE "$usage" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "$mode/$fs: the launch's arguments were refused"; exit 1; }
      grep -qx "window_mode = \"''${fs#*:}\"" "$s/data/ico-pc/ico-pc/config.toml" ||
        { cat "$s/data/ico-pc/ico-pc/config.toml"; echo "$mode/$fs: wrong window mode"; exit 1; }
    done
  done
  touch $out
''
