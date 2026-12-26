# RampageRE's first-run unpack. With a fake chdman and 7zz: a failed unpack
# (a full disk, the wrong disc) must exit, say so and leave nothing behind.
# With the real environment, on CHDs made here: the DVD and both CD kinds
# unpack, and the real game gets exactly the launcher's arguments, windowed
# and full screen, and reaches reading the data (PCSX2's -fullscreen once
# reached it as a stray word).
{ pkgs, packages }:
let
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs;
    inherit (pkgs) lib;
  };
  # chdman fails while $FAKE_FAIL is set and counts its extractions in $FAKE_RUNS.
  chdman = pkgs.writeShellScript "chdman" ''
    if [ "$1" = info ]; then echo "Metadata:     Tag='DVD '  Index=0  Length=1 bytes"; exit 0; fi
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

  real = packages.env-ps2-usa_rampage_total_destruction-pc;
  game = packages.rampagere;
  # The disc's three names, zero-filled: no game in them, so the game stops at the VOL.
  # A raw CD is how PS2 CDs are dumped (MODE2/2352); createcd on an .iso makes MODE1/2048.
  discs =
    pkgs.runCommand "rampagere-discs"
      {
        nativeBuildInputs = [
          pkgs.mame-tools
          pkgs.xorriso
        ];
      }
      ''
        mkdir -p d $out
        head -c 65536 /dev/zero >d/RAMPAGE.VOL
        printf 'BOOT2 = cdrom0:\\SLUS_213.23;1\r\n' >d/SYSTEM.CNF
        head -c 4096 /dev/zero >d/SLUS_213.23
        xorriso -as mkisofs -quiet -o disc.iso d
        chdman createdvd -i disc.iso -o $out/dvd.chd
        chdman createcd -i disc.iso -o $out/cd-mode1.chd
        split -b 2048 -d -a 5 disc.iso s.
        for s in s.*; do head -c 24 /dev/zero; cat "$s"; head -c 280 /dev/zero; done >raw.bin
        printf 'FILE "raw.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >raw.cue
        chdman createcd -i raw.cue -o $out/cd-mode2.chd
        head -c 4194304 /dev/zero >blank.iso
        chdman createdvd -i blank.iso -o $out/blank-dvd.chd
        chdman createcd -i blank.iso -o $out/blank-cd.chd
      '';
in
pkgs.runCommand "check-rampagere-prelaunch"
  {
    nativeBuildInputs = [
      pkgs.strace
      pkgs.binutils
    ];
  }
  ''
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

    # The real launcher, chdman, 7zz, bchunk and game. HOME is the build's, not a person's.
    export HOME=$TMPDIR/home
    mkdir -p "$HOME"
    play() { # disc, GOTG_FULLSCREEN; the game's argv in $TMPDIR/argv
      st=$TMPDIR/real
      rm -rf "$st" "$TMPDIR/trace"
      if GOTG_ENV_STATE=$st GOTG_FULLSCREEN=$2 strace -f -qq -s 4096 -e trace=execve -e signal=none \
        -o "$TMPDIR/trace" ${real}/bin/gotg-play ${discs}/$1 >"$TMPDIR/out" 2>"$TMPDIR/err"; then
        cat "$TMPDIR/err"; echo "$1: a disc with no game in it played"; exit 1
      fi
      sed -n 's|.*execve("${game}/bin/rampage", \[\(.*\)\], .*|\1|p' "$TMPDIR/trace" \
        | sed 's/^"//; s/"$//; s/", "/\n/g' >"$TMPDIR/argv"
    }

    for disc in blank-dvd.chd blank-cd.chd; do
      play $disc 0
      grep -q "could not unpack Rampage" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "$disc: no reason given"; exit 1; }
      grep -q "Cannot open the file as archive" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "$disc: 7zz's reason was lost"; exit 1; }
      [ ! -e "$st/assets" ] || { echo "$disc: a failed unpack left assets/ behind"; exit 1; }
      [ ! -s "$TMPDIR/argv" ] || { echo "$disc: the game started"; exit 1; }
    done

    strings -n 3 ${game}/bin/rampage >"$TMPDIR/options"
    for disc in dvd.chd cd-mode1.chd cd-mode2.chd; do
      for fs in 0 1; do
        play $disc $fs
        [ "$(cat "$st/assets/.gotg-rampagere" 2>/dev/null)" = 1 ] || { cat "$TMPDIR/err"; echo "$disc: did not unpack"; exit 1; }
        [ ! -e "$st/assets/iso" ] || { echo "$disc: the image was kept"; exit 1; }
        # Its message goes to stderr, or with no display a dialog through zenity.
        grep -qF "Cannot read $st/assets/RAMPAGE.VOL." "$TMPDIR/err" "$TMPDIR/trace" \
          || { cat "$TMPDIR/err" "$TMPDIR/argv"; echo "$disc: the game never got to the data"; exit 1; }
        ! grep -qiE "usage|unknown (argument|option)" "$TMPDIR/err" || { cat "$TMPDIR/err"; exit 1; }
        [ "$(sed -n 2p "$TMPDIR/argv")" = "$st/assets/RAMPAGE.VOL" ] || { cat "$TMPDIR/argv"; echo "$disc: not the VOL first"; exit 1; }
        # Anything after the VOL must be one of the game's own options, or it is
        # a positional that changes the city (or nothing) and says nothing.
        tail -n +3 "$TMPDIR/argv" | while read -r a; do
          grep -qxF -- "$a" "$TMPDIR/options" || { echo "$disc: $a is no option of the game"; exit 1; }
        done || exit 1
        cp "$TMPDIR/argv" "$TMPDIR/argv.$fs"
      done
      grep -qxF -- --shell "$TMPDIR/argv.0" || { echo "$disc: no --shell, so the viewer"; exit 1; }
      [ "$(wc -l <"$TMPDIR/argv.1")" -eq "$(($(wc -l <"$TMPDIR/argv.0") + 1))" ] \
        || { cat "$TMPDIR/argv.0" "$TMPDIR/argv.1"; echo "$disc: full screen is not one more option"; exit 1; }
    done
    touch $out
  ''
