# OpenGOAL's first-run build, run with a fake extractor on a real CHD: a failed
# build (a disc upstream does not list) must exit, say why and leave nothing the
# next launch trusts; a good one must leave only what gk reads. Then the real
# extractor and gk through each game's built launcher: a disc with no game on
# it, as a DVD CHD and as both kinds of CD CHD, must get past the arguments to
# the disc being refused, and gk, full screen or not, must get exactly the
# env's arguments and run on into its kernel (Sly's once died on "Unknown argument").
{ pkgs, packages }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  chdman = "${pkgs.mame-tools}/bin/chdman";
  # Fails while $FAKE_FAIL is set; counts its runs in $FAKE_RUNS and keeps the ISO it got.
  fake = pkgs.runCommand "opengoal-fake" { version = "0.0.1"; } ''
    mkdir -p $out/bin $out/share/opengoal/data/goal_src
    touch $out/share/opengoal/data/goal_src/game.gp
    cat >$out/bin/extractor <<'EOF'
    #!${pkgs.runtimeShell}
    echo run >>"$FAKE_RUNS"
    iso="$1"
    while [ $# -gt 0 ]; do [ "$1" = --proj-path ] && data="$2"; shift; done
    cp "$iso" "$FAKE_SEEN"
    mkdir -p "$data/log" "$data/iso_data/jak2" "$data/decompiler_out/jak2"
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Serial 'SLUS-00000' not found in the validation database" | tee "$data/log/extractor.log" >&2
      exit 4010
    fi
    mkdir -p "$data/out/jak2/iso"
    touch "$data/out/jak2/iso/GAME.CGO"
    EOF
    chmod +x $out/bin/extractor
  '';
  env = helpers.opengoalPort {
    emulator = fake;
    game = "jak2";
  };
  # The launcher's helpers a preLaunch calls (lib.nix embeds the file before it).
  starting = builtins.readFile ../../src/client/env/starting.sh;
  launch = pkgs.writeText "opengoal-prelaunch.sh" (starting + env.preLaunch);

  real = packages.opengoal;
  games = {
    jak1 = {
      file = "usa.jak_and_daxter_the_precursor_legacy_rev1";
      serial = "SCUS_971.24";
    };
    jak2 = {
      file = "usa.jak_ii_v2_01";
      serial = "SCUS_972.65";
    };
    jak3 = {
      file = "usa.jak_3";
      serial = "SCUS_973.30";
    };
  };
  # The env's own attrset and its built launcher, so the arguments checked are the ones it passes.
  envOf = g: {
    attrs = import ../../src/client/env/games/ps2/${g.file}.pc.nix {
      inherit helpers;
      gotgPkgs = packages;
    };
    built = packages."env-ps2-${lib.replaceStrings [ "." ] [ "_" ] g.file}-pc";
  };
  # gk's argv as strace prints it; the check fills in @STATE@.
  argvOf =
    attrs:
    lib.concatMapStringsSep ", " (
      a: ''"${lib.replaceStrings [ "{state}" ] [ "@STATE@" ] a}"''
    ) attrs.args;
  # An ISO 9660 that boots SERIAL and holds nothing else of the game, small
  # (a CD) or past the extractor's 1 GB floor (a DVD), as each kind of CHD.
  blanks =
    serial:
    pkgs.runCommand "opengoal-blank-${serial}"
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
      '';
in
pkgs.runCommand "check-opengoal-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs FAKE_SEEN=$TMPDIR/seen.iso
  head -c $((2048 * 512)) /dev/urandom >$TMPDIR/game.iso
  ${chdman} createdvd -i $TMPDIR/game.iso -o $target >/dev/null
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed build launched the game"; exit 1; fi
  grep -q "could not build jak2" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "validation database" "$TMPDIR/err" || { echo "the extractor's own reason was lost"; exit 1; }
  grep -q "validation database" "$state/extractor-failed.log" || { echo "the extractor's log was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed build left assets/ behind"; exit 1; }
  cmp -s "$TMPDIR/game.iso" "$FAKE_SEEN" || { echo "the ISO out of the CHD is not the disc"; exit 1; }

  if (export target=$TMPDIR/game.iso; run); then echo "a target that is no CHD launched the game"; exit 1; fi
  [ ! -e "$state/assets" ] || { echo "a failed conversion left assets/ behind"; exit 1; }

  run || { cat "$TMPDIR/err"; echo "a good build failed"; exit 1; }
  [ "$(cat "$state/assets/.gotg-opengoal")" = 0.0.1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }
  [ -f "$state/assets/data/out/jak2/iso/GAME.CGO" ] || { echo "the compiled game is missing"; exit 1; }
  [ -f "$state/assets/data/goal_src/game.gp" ] || { echo "upstream's data/ was not copied"; exit 1; }
  for gone in disc.iso data/iso_data data/decompiler_out; do
    [ ! -e "$state/assets/$gone" ] || { echo "$gone was kept"; exit 1; }
  done
  [ ! -e "$state/extractor-failed.log" ] || { echo "a stale failure log was kept"; exit 1; }

  runs=$(wc -l <"$FAKE_RUNS")
  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq "$runs" ] || { echo "a stamped copy was built again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  # From here the real thing: each game's built launcher, its own chdman, extractor and gk.
  export HOME=$TMPDIR/home XDG_RUNTIME_DIR=$TMPDIR/run
  mkdir -p "$HOME" && mkdir -m 700 "$XDG_RUNTIME_DIR"
  ulimit -c 0
  parsed() { ! grep -Eqi "argument was not expected|run with --help|unknown (option|argument)" "$TMPDIR/err"; }
  ${lib.concatStrings (
    lib.mapAttrsToList (
      game: g:
      let
        e = envOf g;
      in
      ''
        blanks=${blanks g.serial}
        cd_bytes=$(cat "$blanks/cd-bytes")
        for mode in dvd cd-mode1 cd-mode2; do
          export GOTG_ENV_STATE=$TMPDIR/${game}-$mode
          if (cd "$TMPDIR" && ${e.built}/bin/gotg-play "$blanks/$mode.chd" </dev/null) 2>"$TMPDIR/err" >&2; then
            echo "${game} $mode: a disc with no game built"; exit 1
          fi
          parsed || { cat "$TMPDIR/err"; echo "${game} $mode: a tool refused its arguments"; exit 1; }
          grep -q "could not build ${game}" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "${game} $mode: no reason given"; exit 1; }
          # A DVD is read as ISO 9660 to its files; a CD stops at its size,
          # which is only its 2048-byte sectors' when it was read as a CD.
          case $mode in
            dvd) wants=("Extracting ${g.serial}" "doesn't have a DGO folder") ;;
            *) wants=("too small or corrupted! Size is: $cd_bytes") ;;
          esac
          for want in "''${wants[@]}"; do
            grep -qF "$want" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "${game} $mode: not refused for the disc ($want)"; exit 1; }
          done
          [ ! -e "$GOTG_ENV_STATE/assets" ] || { echo "${game} $mode: a failed build left assets/ behind"; exit 1; }
        done

        # Built already, but with no compiled game in it: gk itself, traced for its exact argv.
        for fullscreen in 1 0; do
          export GOTG_ENV_STATE=$TMPDIR/${game}-game-$fullscreen
          mkdir -p "$GOTG_ENV_STATE/assets"
          cp -r --no-preserve=mode ${real}/share/opengoal/data "$GOTG_ENV_STATE/assets/data"
          echo ${real.version} >"$GOTG_ENV_STATE/assets/.gotg-opengoal"
          if (cd "$TMPDIR" && GOTG_FULLSCREEN=$fullscreen timeout 120 ${pkgs.strace}/bin/strace -f -qq -s 4096 \
            -e trace=execve -e signal=none -o "$TMPDIR/trace" ${e.built}/bin/gotg-play "$blanks/dvd.chd" </dev/null) 2>"$TMPDIR/err" >&2; then
            echo "${game}: started with no compiled game"; exit 1
          fi
          want='execve("${real}/share/opengoal/gk", ["${real}/share/opengoal/gk", ${argvOf e.attrs}]'
          want="''${want//@STATE@/$GOTG_ENV_STATE}"
          grep -qF "$want" "$TMPDIR/trace" || { grep gk "$TMPDIR/trace"; echo "${game} GOTG_FULLSCREEN=$fullscreen: gk did not get exactly $want"; exit 1; }
          parsed || { cat "$TMPDIR/err"; echo "${game} GOTG_FULLSCREEN=$fullscreen: gk refused its arguments"; exit 1; }
          for line in "set project path: $GOTG_ENV_STATE/assets/data" "dkernel: boot mode" "dkernel: fakeiso mode" \
            "No such file or directory: '$GOTG_ENV_STATE/assets/data/out/${game}/iso'"; do
            grep -qF "$line" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "${game} GOTG_FULLSCREEN=$fullscreen: no \"$line\""; exit 1; }
          done
        done
      ''
    ) games
  )}
  touch $out
''
