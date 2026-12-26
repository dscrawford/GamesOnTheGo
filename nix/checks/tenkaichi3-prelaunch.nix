# Tenkaichi3Decomp's first-run unpack. With a fake chdman and setup: a failed
# unpack (a full disk, the wrong disc) must exit, say so and leave nothing behind.
# With the built launcher and the real chdman, setup and game, on test discs in
# each CHD mode: the setup must get the disc as an ISO and get to its checksums,
# and the game must start with the launch's arguments and environment, windowed
# and full screen (a stray argument once failed every Sly launch).
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs lib;
  };
  # chdman fails while $FAKE_FAIL is set and counts its runs in $FAKE_RUNS.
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

  launcher = "${packages.env-ps2-usa_dragon_ball_z_budokai_tenkaichi_3-pc}/bin/gotg-play";
  port = helpers.tenkaichi3Port { emulator = packages.tenkaichi3; };
  exe = "${packages.tenkaichi3}/bin/${port.bin}";
  # The game's argv as strace prints it, from the port's own args: a
  # placeholder added there is not rendered here, so the check fails on drift.
  argv = "[" + lib.concatMapStringsSep ", " (a: ''"${a}"'') ([ exe ] ++ port.args) + "]";
  # One ISO 9660 disc with the USA files' names (not their bytes), as a DVD CHD,
  # a CD CHD from the ISO and a raw MODE2/2352 CD CHD; and a blank DVD.
  discs =
    pkgs.runCommand "tenkaichi3-test-discs"
      {
        nativeBuildInputs = [
          pkgs.mame-tools
          pkgs.xorriso
        ];
      }
      ''
        mkdir -p root/BIN $out
        echo test >root/SLUS_216.78
        echo test >root/BIN/DBZP.BIN
        xorriso -as mkisofs -quiet -V BT3 -o $out/disc.iso root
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

  # The real launch. PATH is empty so a tool the launcher only finds on this
  # builder's PATH fails here too.
  export HOME=$TMPDIR
  s=$TMPDIR/real
  play() {
    rc=0
    (cd "$TMPDIR" && GOTG_ENV_STATE=$s GOTG_FULLSCREEN=$1 PATH=/var/empty \
      ${pkgs.strace}/bin/strace -f -qq -v -s 4096 -e trace=execve -o "$TMPDIR/trace" \
      ${launcher} "$2") >"$TMPDIR/out" 2>"$TMPDIR/err" || rc=$?
  }
  fail() {
    cat "$TMPDIR/err"
    printf "\n%s\n" "$*"
    exit 1
  } >&2
  setup="$s/assets/setup/Tenkaichi3Decomp-setup"
  for disc in dvd cd2048 cd2352; do
    rm -rf "$s"
    play 1 ${discs}/$disc.chd
    grep -qF "execve(\"$setup\", [\"$setup\", \"--install\", \"$s/assets/iso/disc.iso\"]" "$TMPDIR/trace" \
      || fail "$disc: the setup was not run on the ISO"
    # The files are only their names, so the setup reads the disc and refuses them.
    grep -q "do not have the expected checksums" "$TMPDIR/err" || fail "$disc: the setup stopped before the disc"
    grep -q "could not unpack Budokai Tenkaichi 3" "$TMPDIR/err" || fail "$disc: no reason given"
    [ "$rc" = 1 ] || fail "$disc: exited $rc, not 1"
    [ ! -e "$s/assets" ] || fail "$disc: a refused disc left assets/ behind"
    if grep -qF 'execve("${exe}"' "$TMPDIR/trace"; then fail "$disc: a refused disc started the game"; fi
  done

  rm -rf "$s"
  play 1 ${discs}/blank.chd
  grep -q "Extraction complete" "$TMPDIR/err" || fail "chdman did not extract the blank DVD"
  grep -q "This file is not a disc image" "$TMPDIR/err" || fail "the setup's own reason was lost"
  [ ! -e "$s/assets" ] || fail "a blank disc left assets/ behind"

  # The game, as an unpacked copy would start it; there is no data, so it says so.
  for fs in 1 0; do
    rm -rf "$s"
    mkdir -p "$s/assets/gamedata" && echo 1 >"$s/assets/.gotg-tenkaichi3"
    play "$fs" ${discs}/dvd.chd
    grep -F 'execve("${exe}", ${argv}, ' "$TMPDIR/trace" >"$TMPDIR/exec" \
      || fail "full screen $fs: the game was not started with the port's args alone"
    for v in "BT3_FULLSCREEN=$fs" "BT3_DATA=$s/assets/gamedata" BT3_UPDATE_CHECK=0; do
      grep -qF "\"$v\"" "$TMPDIR/exec" || fail "full screen $fs: the game's environment lacks $v"
    done
    [ "$rc" = 2 ] || fail "full screen $fs: the game exited $rc, not 2"
    grep -qF "the game's program was not found: $s/assets/gamedata/disc/SLUS_216.78" "$TMPDIR/err" \
      || fail "full screen $fs: the game stopped before its data"
  done
  touch $out
''
