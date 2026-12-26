# OpenGOAL's first-run build, run with a fake extractor on a real CHD: a failed
# build (a disc upstream does not list) must exit, say why and leave nothing the
# next launch trusts; a good one must leave only what gk reads.
{ pkgs }:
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
  launch = pkgs.writeText "opengoal-prelaunch.sh" env.preLaunch;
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
  touch $out
''
