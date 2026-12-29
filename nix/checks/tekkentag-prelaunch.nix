# The Tekken Tag port's first-run unpack. With a fake chdman and ttt: a failed
# unpack (a full disk, the wrong disc) must exit, say so and leave nothing. With
# the real environment, on blank DVD and CD CHDs: each goes through the right
# chdman extraction to the port's own disc check, and the game gets only the
# env's arguments and the full-screen choice, windowed and full screen.
{ pkgs, packages }:
let
  helpers = import ../../src/client/env/machinery/helpers.nix {
    inherit pkgs;
    inherit (pkgs) lib;
  };
  # Fails while $FAKE_FAIL is set, counts its extractions in $FAKE_RUNS, and
  # reports a DVD-mode CHD while $FAKE_DVD is set.
  chdman = pkgs.writeShellScript "chdman" ''
    if [ "$1" = info ]; then
      if [ -n "''${FAKE_DVD:-}" ]; then
        echo "Metadata:     Tag='DVD '  Index=0  Length=1 bytes"
      else
        echo "Metadata:     Tag='CHT2'  Index=0  Length=93 bytes"
      fi
      exit 0
    fi
    echo "$1" >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Error writing file (out of space)" >&2
      exit 1
    fi
    echo image >"$out"
  '';
  # Refuses the disc while $FAKE_EU is set, as the port does another region's.
  fake = pkgs.writeTextDir "bin/ttt" ''
    #!${pkgs.runtimeShell}
    [ "$1" = --setup ] && [ "$2" = "$TTT_DISC" ] || { echo "bad call: $*" >&2; exit 9; }
    if [ -n "''${FAKE_EU:-}" ]; then
      echo "ttt: $2 boots SCES_500.01: it is not the USA release" >&2
      exit 4
    fi
    echo data >"$TTT_DATA"
  '';
  emulator = pkgs.runCommand "tekkentag-fake" { } ''
    cp -r ${fake} $out && chmod -R u+w $out && chmod +x $out/bin/ttt
  '';
  env = helpers.tekkentagPort {
    inherit emulator;
    chdman = "${chdman}";
  };
  launch = pkgs.writeText "tekkentag-prelaunch.sh" (
    env.preLaunch
    + ''
      printf '%s %s %s\n' "$TTT_DISC" "$TTT_FULLSCREEN" "$PWD" >"$TMPDIR/launched"
    ''
  );
  real = packages.env-ps2-usa_tekken_tag_tournament_v2_00-pc;
  game = packages.tekkentag;
  # What the env asks ttt for, from its own attrset: nothing (the disc is TTT_DISC).
  argc = toString (builtins.length (helpers.tekkentagPort { emulator = game; }).args + 1);
  # No game on any: a DVD, a CD as createcd makes one from an .iso
  # (MODE1/2048) and one as PS2 CDs are dumped, this disc included (MODE2/2352).
  discs = pkgs.runCommand "tekkentag-discs" { nativeBuildInputs = [ pkgs.mame-tools ]; } ''
    mkdir -p $out
    head -c 4194304 /dev/zero >blank.iso
    chdman createdvd -i blank.iso -o $out/blank-dvd.chd
    chdman createcd -i blank.iso -o $out/blank-cd-mode1.chd
    head -c $((2048 * 2352)) /dev/zero >raw.bin
    printf 'FILE "raw.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >raw.cue
    chdman createcd -i raw.cue -o $out/blank-cd-mode2.chd
  '';
in
pkgs.runCommand "check-tekkentag-prelaunch" { nativeBuildInputs = [ pkgs.strace ]; } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && gotg_fullscreen=--fullscreen ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack Tekken Tag" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "out of space" "$TMPDIR/err" || { echo "chdman's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  if FAKE_EU=1 run; then echo "a refused disc launched"; exit 1; fi
  grep -q "SCES_500.01" "$TMPDIR/err" || { echo "the port's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a refused disc left assets/ behind"; exit 1; }

  echo card >"$state/user/saves/card"
  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-tekkentag")" = 1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -s "$state/assets/ttt.dat" ] || { echo "no data file"; exit 1; }
  [ "$(cat "$TMPDIR/launched")" = "$state/assets/disc.cue 1 $state/user" ] || { cat "$TMPDIR/launched"; echo "wrong launch"; exit 1; }
  [ "$(cat "$state/user/saves/card")" = card ] || { echo "the save was touched"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 3 ] || { echo "a stamped copy was unpacked again"; exit 1; }

  rm -rf "$state/assets"
  FAKE_DVD=1 run || { cat "$TMPDIR/err"; echo "a DVD-mode CHD failed"; exit 1; }
  [ "$(tail -n1 "$FAKE_RUNS")" = extractdvd ] || { echo "a DVD-mode CHD was not read as one"; exit 1; }
  [ "$(cut -d' ' -f1 "$TMPDIR/launched")" = "$state/assets/disc.iso" ] || { echo "the .iso was not the disc"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # The real launcher, chdman and ttt. HOME is the build's, not a person's.
  export HOME=$TMPDIR/home
  mkdir -p "$HOME"
  st=$TMPDIR/real
  play() { # disc, GOTG_FULLSCREEN; what ran in $TMPDIR/trace
    GOTG_ENV_STATE=$st GOTG_FULLSCREEN=$2 strace -f -qq -v -s 4096 -e trace=execve -e signal=none \
      -o "$TMPDIR/trace" ${real}/bin/gotg-play "$1" >"$TMPDIR/out" 2>"$TMPDIR/err"
  }
  ran() { grep -F "execve(\"$1\"" "$TMPDIR/trace" | sed 's/^[0-9]* *//'; }

  for disc in blank-dvd blank-cd-mode1 blank-cd-mode2; do
    rm -rf "$st"
    if play ${discs}/$disc.chd 0; then cat "$TMPDIR/err"; echo "$disc: a blank disc played"; exit 1; fi
    case $disc in
      blank-dvd) tool=extractdvd image=$st/assets/disc.iso ;;
      *) tool=extractcd image=$st/assets/disc.cue ;;
    esac
    ran ${pkgs.mame-tools}/bin/chdman | grep -q "\"$tool\"" || { cat "$TMPDIR/trace"; echo "$disc: not $tool"; exit 1; }
    ran ${game}/bin/ttt | grep -qF "\"--setup\", \"$image\"" || { cat "$TMPDIR/trace"; echo "$disc: ttt was not given $image"; exit 1; }
    # Past the arguments, to the port's own look at the disc.
    grep -qF "no Tekken Tag Tournament disc at $image" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "$disc: never got to the disc"; exit 1; }
    grep -q "could not unpack Tekken Tag" "$TMPDIR/err" || { echo "$disc: no reason given"; exit 1; }
    [ ! -e "$st/assets" ] || { echo "$disc: a failed unpack left assets/ behind"; exit 1; }
  done

  # The game itself, on a stamped blank CD: it runs headless here and must stop
  # at the disc the launcher named, with only the env's arguments.
  for fs in 0 1; do
    rm -rf "$st"
    mkdir -p "$st/assets"
    ${pkgs.mame-tools}/bin/chdman extractcd -i ${discs}/blank-cd-mode2.chd -o "$st/assets/disc.cue" >/dev/null
    echo 1 >"$st/assets/.gotg-tekkentag"
    if play ${discs}/blank-cd-mode2.chd $fs; then echo "a blank disc played"; exit 1; fi
    grep -qF "no disc: run" "$TMPDIR/err" && grep -qF "last tried $st/assets/disc.cue)" "$TMPDIR/err" \
      || { cat "$TMPDIR/err"; echo "the game never got to the launcher's disc"; exit 1; }
    call="$(ran ${game}/bin/ttt | head -n1)"
    [ "$(sed 's/^[^[]*\[//; s/\], \[.*//' <<<"$call" | grep -o '", "' | wc -l)" -eq $((${argc} - 1)) ] \
      || { echo "$call"; echo "ttt got arguments the env does not give"; exit 1; }
    grep -qF "\"TTT_FULLSCREEN=$fs\"" <<<"$call" || { echo "$call"; echo "TTT_FULLSCREEN is not $fs"; exit 1; }
    grep -qF "\"TTT_DISC=$st/assets/disc.cue\"" <<<"$call" || { echo "$call"; echo "not the unpacked disc"; exit 1; }
  done
  touch $out
''
