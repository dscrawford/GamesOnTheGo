# OpenRAC's first-run setup, run with fake chdman, extractor and game: a failed
# step must exit, say so and leave nothing the next launch trusts.
{ pkgs }:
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
  [ "$(wc -l <"$FAKE_RUNS")" -eq 4 ] || { cat "$FAKE_RUNS"; echo "a stamped copy was unpacked again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
