# SafeHouse's first-run unpack, run with a fake cane-extractor: a failed unpack
# (a full disk) must exit, say so and leave nothing the next launch trusts.
{ pkgs }:
let
  inherit (pkgs) lib;
  helpers = import ../../src/client/env/machinery/helpers.nix { inherit pkgs lib; };
  # Fails while $FAKE_FAIL is set; counts its runs in $FAKE_RUNS.
  fake = pkgs.runCommand "safehouse-fake" { version = "0.0.1"; } ''
    mkdir -p $out/bin $out/share/safehouse/bin
    cat >$out/bin/cane-extractor <<'EOF'
    #!${pkgs.runtimeShell}
    echo run >>"$FAKE_RUNS"
    while [ $# -gt 0 ]; do [ "$1" = --output ] && out="$2"; shift; done
    if [ -n "''${FAKE_FAIL:-}" ]; then
      echo "Installation requires at least 5.1 GiB of free space" >&2
      exit 1
    fi
    touch "$out/installation.json"
    EOF
    chmod +x $out/bin/cane-extractor
  '';
  env = helpers.safehousePort {
    emulator = fake;
    game = "sly2";
  };
  launch = pkgs.writeText "safehouse-prelaunch.sh" env.preLaunch;
in
pkgs.runCommand "check-safehouse-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack sly2" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "free space" "$TMPDIR/err" || { echo "the extractor's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }

  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/data/.gotg-safehouse")" = 0.0.1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 2 ] || { echo "a stamped copy was unpacked again"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi
  touch $out
''
