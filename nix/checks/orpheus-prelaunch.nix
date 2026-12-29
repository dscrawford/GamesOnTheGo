# Orpheus's first-run CHD -> ISO. With a fake chdman and 7zz: a failed unpack
# (a full disk, the wrong disc) must exit, say so and leave nothing behind.
# With the built launcher and the real chdman, 7zz and p3pc, on test discs in
# each CHD mode: the unpack must give the disc's own ISO and p3pc must start
# with the launch's arguments and environment and stop on the disc, windowed
# and full screen (a stray argument once failed every Sly launch).
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs lib;
  };
  # chdman fails while $FAKE_FAIL is set and counts its extractions in $FAKE_RUNS.
  chdman = pkgs.writeShellScript "chdman" ''
    if [ "$1" = info ]; then echo "Metadata: Tag='DVD '  Index=0  Length=1 bytes"; exit 0; fi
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
      echo "$P4PC_ISO|$RECOMPLAUNCHER_DATA|$P4PC_SAVE_DIR|$P4PC_FULLSCREEN|$P4PC_PRESENT|$P4PC_PRESENT_FIT|$P4PC_UPDATE_CHECK|$RECOMPLAUNCHER|$PWD"
    ''
  );

  launcher = "${packages.env-ps2-usa_shin_megami_tensei_persona_3_fes-pc}/bin/gotg-play";
  port = helpers.orpheusPort { emulator = packages.orpheus; };
  exe = "${packages.orpheus}/bin/${port.bin}";
  # The game's argv as strace prints it, from the port's own args: a
  # placeholder added there is not rendered here, so the check fails on drift.
  argv = "[" + lib.concatMapStringsSep ", " (a: ''"${a}"'') ([ exe ] ++ port.args) + "]";
  # One ISO 9660 disc with the USA ELF's name (not its bytes) in its root, as a
  # DVD CHD, a CD CHD from the ISO and a raw MODE2/2352 CD CHD; and a blank DVD.
  discs =
    pkgs.runCommand "orpheus-test-discs"
      {
        nativeBuildInputs = [
          pkgs.mame-tools
          pkgs.xorriso
        ];
      }
      ''
        mkdir -p root $out
        echo test >root/SLUS_216.21
        xorriso -as mkisofs -quiet -V P3FES -o $out/disc.iso root
        chdman createdvd -i $out/disc.iso -o $out/dvd.chd
        chdman createcd -i $out/disc.iso -o $out/cd2048.chd
        split -b 2048 -a 6 -d $out/disc.iso sector.
        head -c 24 /dev/zero >head
        head -c 280 /dev/zero >tail
        for s in sector.*; do cat head "$s" tail; done >raw.bin
        printf 'FILE "raw.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >raw.cue
        chdman createcd -i raw.cue -o $out/cd2352.chd
        head -c 4194304 /dev/zero >blank.iso
        chdman createdvd -i blank.iso -o $out/blank.chd
      '';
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
  want="$state/assets/disc.iso|$state/user|$state/user/save|0|blit|4:3|0|1|$state/user"
  [ "$(cat "$TMPDIR/out")" = "$want" ] || { cat "$TMPDIR/out"; echo "wrong launch environment"; exit 1; }

  gotg_fullscreen=1 run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was unpacked again"; exit 1; }
  grep -q "|1|blit|4:3|0|1|" "$TMPDIR/out" || { cat "$TMPDIR/out"; echo "full screen was not passed"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # The real launch. PATH is empty so a tool the launcher only finds on this
  # builder's PATH fails here too.
  export HOME=$TMPDIR
  s=$TMPDIR/real
  play() {
    rm -rf "$s"
    rc=0
    (cd "$TMPDIR" && GOTG_ENV_STATE=$s GOTG_FULLSCREEN=$1 PATH=/var/empty \
      ${pkgs.strace}/bin/strace -f -qq -v -s 4096 -e trace=execve -o "$TMPDIR/trace" \
      ${launcher} "$2") >"$TMPDIR/out" 2>"$TMPDIR/err" || rc=$?
  }
  fail() {
    cat "$TMPDIR/err"
    [ ! -f "$s/user/orpheus.log" ] || cat "$s/user/orpheus.log"
    printf "\n%s\n" "$*"
    exit 1
  } >&2
  for disc in dvd cd2048 cd2352; do
    for fs in 1 0; do
      play "$fs" ${discs}/$disc.chd
      cmp -s "$s/assets/disc.iso" ${discs}/disc.iso || fail "$disc: the ISO is not the disc's"
      [ "$(cat "$s/assets/.gotg-orpheus")" = 1 ] || fail "$disc: no stamp after a real unpack"
      [ ! -e "$s/assets/disc.iso.cd" ] || fail "$disc: the CD's bin/cue was kept"
      grep -F 'execve("${exe}", ${argv}, ' "$TMPDIR/trace" >"$TMPDIR/exec" \
        || fail "$disc: p3pc was not started with the port's args alone"
      for v in "P4PC_FULLSCREEN=$fs" "P4PC_ISO=$s/assets/disc.iso" "RECOMPLAUNCHER_DATA=$s/user" \
        "P4PC_SAVE_DIR=$s/user/save" P4PC_PRESENT=blit P4PC_PRESENT_FIT=4:3 \
        P4PC_UPDATE_CHECK=0 RECOMPLAUNCHER=1; do
        grep -qF "\"$v\"" "$TMPDIR/exec" || fail "$disc, full screen $fs: p3pc's environment lacks $v"
      done
      # The ELF is only its name, so p3pc reads the disc and refuses the file.
      [ "$rc" = 1 ] || fail "$disc, full screen $fs: p3pc exited $rc, not 1"
      grep -q "(SLUS_216.21) is damaged" "$s/user/orpheus.log" || fail "$disc: p3pc stopped before the disc"
    done
  done

  play 1 ${discs}/blank.chd
  [ "$rc" = 1 ] || fail "a blank disc exited $rc"
  grep -q "Extraction complete" "$TMPDIR/err" || fail "chdman did not extract the blank DVD"
  grep -q "could not unpack Persona 3 FES" "$TMPDIR/err" || fail "a blank disc gave no reason"
  grep -q "Cannot open the file as archive" "$TMPDIR/err" || fail "7zz's own reason was lost"
  [ ! -e "$s/assets" ] || fail "a blank disc left assets/ behind"
  if grep -qF 'execve("${exe}"' "$TMPDIR/trace"; then fail "a blank disc started p3pc"; fi
  touch $out
''
