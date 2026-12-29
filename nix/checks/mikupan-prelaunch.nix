# MikuPan's first-run extract. With a fake chdman and 7zz: a failed extract
# (a full disk, the wrong disc) must exit, say so and leave nothing behind, and
# mikupan.ini must point at the image without losing the player's settings.
# With the real tools and game, through the built launcher: blank CD and DVD
# CHDs are refused, and stub ones (a raw MODE2 CD, a DVD) become an ISO the
# game mounts before it finds no GPU.
{ pkgs, packages }:
let
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs;
    inherit (pkgs) lib;
  };
  # A DVD, or a MODE1/2048 CD under $FAKE_CD; extracting fails while $FAKE_FAIL
  # is set; counts its extracts in $FAKE_RUNS.
  chdman = pkgs.writeShellScript "chdman" ''
    if [ "$1" = info ]; then
      if [ -n "''${FAKE_CD:-}" ]; then echo "Metadata: Tag='CHT2'"; else echo "Metadata: Tag='DVD '"; fi
      exit 0
    fi
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do
      case "$1" in -o) out="$2" ;; -ob) bin="$2" ;; esac
      shift
    done
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error writing file (out of space)" >&2
      exit 1
    fi
    if [ -n "''${bin:-}" ]; then
      printf 'FILE "disc.bin" BINARY\n  TRACK 01 MODE1/2048\n    INDEX 01 00:00:00\n' >"$out"
      echo iso >"$bin"
    else
      echo iso >"$out"
    fi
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
  launch = pkgs.writeText "mikupan-prelaunch.sh" (
    env.preLaunch
    + ''
      printf %s "$SDL_VIDEO_DRIVER" >"$TMPDIR/video"
      printf %s "$SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS" >"$TMPDIR/background"
    ''
  );

  real = packages.env-ps2-usa_fatal_frame-pc;
  tools = {
    nativeBuildInputs = [
      pkgs.mame-tools
      pkgs.xorriso
    ];
  };
  blank =
    mode:
    pkgs.runCommand "blank-${mode}.chd" tools ''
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
  # An ISO with the US disc's names and nothing real in them, as a DVD CHD or
  # as a raw MODE2/2352 CD (each 2048 bytes behind a 24-byte header), as dumped.
  stub =
    mode:
    pkgs.runCommand "stub-${mode}.chd" tools ''
      mkdir root
      echo boot >root/SLUS_203.88
      head -c 65536 /dev/zero >root/IMG_HD.BIN
      head -c 65536 /dev/zero >root/IMG_BD.BIN
      xorriso -as mkisofs -o stub.iso root
      if [ ${mode} = dvd ]; then
        chdman createdvd -i stub.iso -o $out
      else
        n=$(($(stat -c %s stub.iso) / 2048))
        for i in $(seq 0 $((n - 1))); do
          head -c 24 /dev/zero
          dd if=stub.iso bs=2048 skip=$i count=1 status=none
          head -c 280 /dev/zero
        done >stub.bin
        printf 'FILE "stub.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >stub.cue
        chdman createcd -i stub.cue -o $out
      fi
    '';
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

  FAKE_CD=1 run || { cat "$TMPDIR/err"; echo "a CD extract failed"; exit 1; }
  [ -s "$state/assets/disc.iso" ] && [ ! -e "$state/assets/cd" ] || { echo "a CD did not become one ISO"; exit 1; }
  rm -rf "$state"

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
  [ "$(cat "$TMPDIR/video")" = wayland,x11 ] || { echo "Wayland is not tried before X11"; exit 1; }
  [ "$(cat "$TMPDIR/background")" = 1 ] || { echo "a pad is not heard without keyboard focus"; exit 1; }
  SDL_VIDEO_DRIVER=x11 run
  [ "$(cat "$TMPDIR/video")" = x11 ] || { echo "the player's video driver was overridden"; exit 1; }
  [ "$(grep -c '^\[paths\]' "$ini")" = 1 ] || { cat "$ini"; echo "a section was doubled"; exit 1; }
  [ "$(grep -c '^iso_path' "$ini")" = 1 ] || { cat "$ini"; echo "a key was doubled"; exit 1; }

  gotg_fullscreen="" run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 4 ] || { echo "a stamped copy was extracted again"; exit 1; }
  grep -qx "is_fullscreen = 0" "$ini" || { cat "$ini"; echo "windowed not set"; exit 1; }

  rm "$ini" && run
  grep -qx "iso_path = $state/assets/disc.iso" "$ini" || { cat "$ini"; echo "no ini made on a first run"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # The real launcher, tools and game, as `gotg play` starts them. Only PATH's
  # coreutils, so a bare tool in the launch fails here too.
  unset XDG_DATA_HOME gotg_fullscreen
  export HOME=$TMPDIR/home PATH=${pkgs.coreutils}/bin
  for mode in cd dvd; do
    case $mode in
      cd) chd=${blank "cd"} ;;
      dvd) chd=${blank "dvd"} ;;
    esac
    s=$TMPDIR/blank-$mode
    if GOTG_ENV_STATE=$s ${real}/bin/gotg-play "$chd" >"$TMPDIR/out" 2>&1; then
      cat "$TMPDIR/out"; echo "blank $mode: launched"; exit 1
    fi
    ${pkgs.gnugrep}/bin/grep -q "could not extract Fatal Frame" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "blank $mode: no reason"; exit 1; }
    [ ! -e "$s/assets" ] || { echo "blank $mode: left assets/ behind"; exit 1; }
  done

  # SDL's offscreen driver stands in for a display, to get the game as far as its GPU.
  for run in cd:0:0 dvd:1:1; do
    mode=''${run%%:*} fs=''${run#*:}
    case $mode in
      cd) chd=${stub "cd"} ;;
      dvd) chd=${stub "dvd"} ;;
    esac
    s=$TMPDIR/stub-$mode
    if SDL_VIDEO_DRIVER=offscreen SDL_AUDIO_DRIVER=dummy GOTG_FULLSCREEN=''${fs%%:*} GOTG_ENV_STATE=$s \
      ${real}/bin/gotg-play "$chd" >"$TMPDIR/out" 2>&1; then
      cat "$TMPDIR/out"; echo "stub $mode: a stub disc played"; exit 1
    fi
    g() { ${pkgs.gnugrep}/bin/grep "$@"; }
    g -qF "Mounted disc image $s/assets/disc.iso (3 files)" "$TMPDIR/out" ||
      { cat "$TMPDIR/out"; echo "stub $mode: the game did not mount the extracted ISO"; exit 1; }
    g -q "No supported SDL_GPU backend found" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "stub $mode: stopped before the GPU"; exit 1; }
    [ "$(cat "$s/assets/.gotg-mikupan")" = 1 ] && [ ! -e "$s/assets/cd" ] || { ls -R "$s/assets"; echo "stub $mode: not one stamped ISO"; exit 1; }
    g -qx "is_fullscreen = ''${fs#*:}" "$s/data/Mikompilation/MikuPan/mikupan.ini" ||
      { cat "$s/data/Mikompilation/MikuPan/mikupan.ini"; echo "stub $mode: wrong full screen"; exit 1; }
  done
  touch $out
''
