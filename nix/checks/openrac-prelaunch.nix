# OpenRAC's first-run setup. With fake chdman, extractor and game: a failed
# step must exit, say so and leave nothing the next launch trusts. With the
# real ones, through each game's built launcher: a disc with no game on it,
# as a DVD CHD (SYSTEM.CNF spaced or not) and as both kinds of CD CHD, must
# get past every tool's arguments to the disc being refused, and the game,
# full screen or not, past its arguments to the missing files (Sly's once
# failed on "Unknown argument").
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  # Each records its run in $FAKE_RUNS and fails when $FAKE_FAIL names it.
  tool =
    name: body:
    pkgs.writeShellScript name ''
      echo ${name} >>"$FAKE_RUNS"
      if [ "''${FAKE_FAIL:-}" = ${name} ]; then
        echo "${name}: error 4002: the boot executable is not the build OpenRAC knows" >&2
        exit 1
      fi
      ${body}
    '';
  tools = {
    chdman = tool "chdman" ''
      [ "$1" != info ] || { echo "Metadata: Tag='DVD '  Index=0"; exit 0; }
      while [ $# -gt 0 ]; do [ "$1" = -o ] && out="$2"; shift; done
      echo iso >"$out"
    '';
    openrac-disc-files = tool "openrac-disc-files" ''
      img="$1"
      while [ $# -gt 0 ]; do [ "$1" = --proj-path ] && out="$2"; shift; done
      mkdir -p "$out/iso_data/rac1" && touch "$out/iso_data/rac1/sectors.tsv"
      ln -s "$img" "$out/iso_data/rac1/disc.iso"
    '';
    openrac-extract = tool "openrac-extract" ''mkdir -p "$3" && touch "$3/levels-4.json"'';
    openrac-rac1-ntsc = tool "openrac-rac1-ntsc" ''touch "$4/verified-4.json"'';
  };
  fake = pkgs.runCommand "openrac-fake" { version = "0.0.1"; } ''
    mkdir -p $out/bin
    ${lib.concatStrings (lib.mapAttrsToList (n: s: "ln -s ${s} $out/bin/${n}\n") tools)}
  '';
  env = helpers.openracPort {
    emulator = fake;
    game = "rac1";
    disc = "ntsc";
    chdman = "${fake}/bin/chdman";
  };
  launch = pkgs.writeText "openrac-prelaunch.sh" env.preLaunch;

  real = packages.openrac;
  # The fake unpack with the real game, for the level check the real unpack never reaches here.
  hybrid = pkgs.runCommand "openrac-hybrid" { inherit (real) version; } ''
    mkdir -p $out/bin
    ln -s ${tools.openrac-disc-files} $out/bin/openrac-disc-files
    ln -s ${tools.openrac-extract} $out/bin/openrac-extract
    ln -s ${real}/bin/openrac-rac1-ntsc $out/bin/openrac-rac1-ntsc
  '';
  hybridLaunch =
    pkgs.writeText "openrac-hybrid-prelaunch.sh"
      (helpers.openracPort {
        emulator = hybrid;
        game = "rac1";
        disc = "ntsc";
        chdman = "${fake}/bin/chdman";
      }).preLaunch;

  games = {
    rac1 = {
      env = packages.env-ps2-usa_ratchet_and_clank-pc;
      serial = "SCUS_971.99";
    };
    rac2 = {
      env = packages.env-ps2-usa_ratchet_and_clank_going_commando_v2_00-pc;
      serial = "SCUS_972.68";
    };
  };
  # An ISO 9660 that boots SERIAL and holds nothing else of the game, small
  # (a CD) or past the extractor's 1 GB floor (a DVD), as each kind of CHD.
  blanks =
    serial:
    pkgs.runCommand "openrac-blank-${serial}"
      {
        nativeBuildInputs = [
          pkgs.mame-tools
          pkgs.xorriso
          pkgs.python3
        ];
      }
      ''
        mkdir -p fs $out
        printf 'BOOT2 = cdrom0:\\%s;1\r\nVER = 1.00\r\n' ${serial} >fs/SYSTEM.CNF
        head -c 65536 /dev/zero >fs/${serial}
        xorriso -as mkisofs -quiet -o cd.iso fs
        stat -c %s cd.iso >$out/cd-bytes
        cp cd.iso dvd.iso
        truncate -s 1000013824 dvd.iso
        chdman createdvd -i dvd.iso -o $out/dvd.chd >/dev/null
        chdman createcd -i cd.iso -o $out/cd-mode1.chd >/dev/null
        python3 -I ${../../tests/fixtures/ps2-cd/raw-mode2.py} cd.iso cd.bin
        printf 'FILE "cd.bin" BINARY\n  TRACK 01 MODE2/2352\n    INDEX 01 00:00:00\n' >cd.cue
        chdman createcd -i cd.cue -o $out/cd-mode2.chd >/dev/null
        # Some discs write it with no spaces around the `=`.
        mkdir tight
        printf 'BOOT2=cdrom0:\\%s;1\r\nVER=1.00\r\n' ${serial} >tight/SYSTEM.CNF
        cp fs/${serial} tight/
        xorriso -as mkisofs -quiet -o tight.iso tight
        truncate -s 1000013824 tight.iso
        chdman createdvd -i tight.iso -o $out/dvd-nospace.chd >/dev/null
      '';
in
pkgs.runCommand "check-openrac-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  for step in chdman openrac-disc-files openrac-extract openrac-rac1-ntsc; do
    if FAKE_FAIL=$step run; then echo "a failed $step launched the game"; exit 1; fi
    grep -q "could not unpack rac1" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
    grep -q "$step: error 4002" "$TMPDIR/err" || { echo "$step's own reason was lost"; exit 1; }
    [ ! -e "$state/assets" ] || { echo "a failed $step left assets/ behind"; exit 1; }
  done

  mkdir -p "$state/cards" && touch "$state/cards/save" "$state/settings.ini"
  : >"$FAKE_RUNS"
  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-openrac")" = 0.0.1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -f "$state/assets/data/port/ntsc/verified-4.json" ] || { echo "the levels were not checked"; exit 1; }
  [ ! -e "$state/assets/disc.iso" ] || { echo "the unpacked image was kept"; exit 1; }
  [ ! -L "$state/assets/data/iso_data/rac1/disc.iso" ] || { echo "a dangling image link was kept"; exit 1; }
  [ -f "$state/cards/save" ] && [ -f "$state/settings.ini" ] || { echo "saves were touched"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 5 ] || { cat "$FAKE_RUNS"; echo "a stamped copy was unpacked again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # The real level check, on levels that are not there.
  export state=$TMPDIR/hybrid
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${hybridLaunch}) 2>"$TMPDIR/err"; then
    echo "rac1: the level check passed with no levels"; exit 1
  fi
  grep -q "level 00: cannot read .*manifest.json" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "rac1: the level check never got to the levels"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed level check left assets/ behind"; exit 1; }

  # From here the real thing: each game's built launcher, its own chdman and tools.
  export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run
  mkdir -p "$HOME" && mkdir -m 700 "$XDG_RUNTIME_DIR"
  parsed() { ! grep -Eqi "unknown option|unrecognized arguments|usage:" "$TMPDIR/err"; }
  ${lib.concatStrings (
    lib.mapAttrsToList (game: g: ''
      blanks=${blanks g.serial}
      cd_bytes=$(cat "$blanks/cd-bytes")
      for mode in dvd dvd-nospace cd-mode1 cd-mode2; do
        export GOTG_ENV_STATE=$TMPDIR/${game}-$mode
        if (cd "$TMPDIR" && ${g.env}/bin/gotg-play "$blanks/$mode.chd") 2>"$TMPDIR/err" >&2; then
          echo "${game} $mode: a disc with no game unpacked"; exit 1
        fi
        parsed || { cat "$TMPDIR/err"; echo "${game} $mode: a tool refused its arguments"; exit 1; }
        grep -q "could not unpack ${game}" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "${game} $mode: no reason given"; exit 1; }
        # A DVD reaches the boot executable's hash; a CD stops at its size,
        # which is only its 2048-byte sectors' when it was read as a CD. The
        # serial is named only once SYSTEM.CNF's BOOT2 line was read.
        case $mode in
          dvd*) want="error 4002: .*${g.serial} SHA-1" ;;
          *) want="error 4041: .*($cd_bytes bytes)" ;;
        esac
        grep -q "$want" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "${game} $mode: not refused for the disc ($want)"; exit 1; }
        [ ! -e "$GOTG_ENV_STATE/assets" ] || { echo "${game} $mode: a failed unpack left assets/ behind"; exit 1; }
      done

      # Set up already, but with none of the disc's files: the game itself.
      for fullscreen in 1 0; do
        export GOTG_ENV_STATE=$TMPDIR/${game}-game-$fullscreen
        mkdir -p "$GOTG_ENV_STATE/assets/data"
        echo ${real.version} >"$GOTG_ENV_STATE/assets/.gotg-openrac"
        if (cd "$TMPDIR" && GOTG_FULLSCREEN=$fullscreen ${g.env}/bin/gotg-play "$blanks/dvd.chd") 2>"$TMPDIR/err" >&2; then
          echo "${game}: started with no game files"; exit 1
        fi
        parsed || { cat "$TMPDIR/err"; echo "${game} GOTG_FULLSCREEN=$fullscreen: the game refused its arguments"; exit 1; }
        grep -q "has no ${g.serial} and sectors.tsv" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "${game} GOTG_FULLSCREEN=$fullscreen: the game never got to its files"; exit 1; }
      done
    '') games
  )}
  touch $out
''
