# SafeHouse's first-run unpack. With a fake cane-extractor: a failed unpack
# (a full disk) must exit, say so, log it and leave nothing the next launch
# trusts. With the real one, on a CHD with no game in it: every Sly must get
# past the arguments to reading the disc (a converter-only flag once failed
# every Sly 2 launch on the Deck).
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
  real = pkgs.callPackage ../../pkgs/safehouse { };
  realLaunch =
    game:
    pkgs.writeText "safehouse-${game}-prelaunch.sh"
      (helpers.safehousePort {
        emulator = real;
        inherit game;
      }).preLaunch;
  blank = pkgs.runCommand "blank.chd" { nativeBuildInputs = [ pkgs.mame-tools ]; } ''
    head -c 4194304 /dev/zero >blank.iso
    chdman createcd -i blank.iso -o $out
  '';
in
pkgs.runCommand "check-safehouse-prelaunch" { } ''
  set -u
  export state=$TMPDIR/state target=$TMPDIR/game.chd FAKE_RUNS=$TMPDIR/runs
  run() { (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -euo pipefail ${launch}) 2>"$TMPDIR/err"; }

  if FAKE_FAIL=1 run; then echo "a failed unpack launched the game"; exit 1; fi
  grep -q "could not unpack sly2" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "no reason given"; exit 1; }
  grep -q "free space" "$TMPDIR/err" || { echo "the extractor's own reason was lost"; exit 1; }
  [ ! -e "$state/assets" ] || { echo "a failed unpack left assets/ behind"; exit 1; }
  grep -q "free space" "$state/safehouse.log" || { echo "the reason is not in safehouse.log"; exit 1; }

  run || { cat "$TMPDIR/err"; echo "a good unpack failed"; exit 1; }
  [ "$(cat "$state/assets/data/.gotg-safehouse")" = 0.0.1 ] || { echo "no stamp after success"; exit 1; }
  [ -f "$state/assets/.gotg-derived" ] || { echo "no uninstall marker"; exit 1; }

  run
  [ "$(wc -l <"$FAKE_RUNS")" -eq 2 ] || { echo "a stamped copy was unpacked again"; exit 1; }

  rm -f "$state/safehouse.log.1"
  GOTG_SAFEHOUSE_LOG="$state/safehouse.log" run
  [ ! -e "$state/safehouse.log.1" ] || { echo "a restart rotated its own log"; exit 1; }

  unset state
  if (cd "$TMPDIR" && ${pkgs.bash}/bin/bash -eu ${launch}) 2>/dev/null; then
    echo "an empty state ran"; exit 1
  fi

  for game in sly1 sly2 sly3; do
    case $game in
      sly1) script=${realLaunch "sly1"} ;;
      sly2) script=${realLaunch "sly2"} ;;
      sly3) script=${realLaunch "sly3"} ;;
    esac
    rm -rf "$TMPDIR/real"
    if (cd "$TMPDIR" && state=$TMPDIR/real target=${blank} ${pkgs.bash}/bin/bash -euo pipefail "$script") 2>"$TMPDIR/err"; then
      echo "$game: a blank disc unpacked"; exit 1
    fi
    grep -q "no PlayStation 2 data track" "$TMPDIR/err" || { cat "$TMPDIR/err"; echo "$game: never got to the disc"; exit 1; }
  done
  touch $out
''
