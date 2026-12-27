# An N64Recomp port ends within the kill switch's grace after SIGTERM, with
# the save it was writing on disk, and a port that goes by itself on SIGTERM
# still does, with its own status.
#
# The port is a stand-in that behaves like RecompFrontend does: on its
# launcher it exits on SIGTERM; in a game it ignores SIGTERM (the "quit?"
# prompt) and, here, has a save in flight -- N64ModernRuntime's .temp, then
# the copy over the .bin. A real port needs Vulkan and a display, which the
# build sandbox has neither of; the real ones were timed by hand (see the PR).
{ pkgs }:
let
  recomp = import ../../src/client/env/emulators/recomp-port.nix {
    inherit pkgs;
    steps = { };
  };
  standIn = pkgs.writeShellScriptBin "FakePort" ''
    saves="$HOME/.config/Port/saves"
    mkdir -p "$saves"
    echo $$ >"$HOME/port.pid"
    case "$FAKE_MODE" in
      launcher) trap 'sleep 0.3; exit 0' TERM ;;
      # A save in flight whose .temp sits unchanged for longer than a window.
      game)
        trap 'printf x >"$saves/id.bin.temp"; sleep 1.2; printf 0123456789 >"$saves/id.bin.temp"
              cp "$saves/id.bin.temp" "$saves/id.bin"; rm "$saves/id.bin.temp"' TERM
        ;;
      # A settings file that never stops changing: the wait is still bounded.
      busy) trap 'while :; do date +%N >"$HOME/.config/Port/graphics.json"; sleep 0.1; done' TERM ;;
    esac
    while :; do sleep 0.05; done
  '';
  port = (recomp.recompPort {
    emulator = standIn;
    bin = "FakePort";
    dir = "Port";
  }).emulator;
  graceMs = "grep -oP 'DEFAULT_GRACE_MS: u64 = \\K[0-9_]+' ${../../rust/crates/gotg-killswitch/src/main.rs} | tr -d _";
in
pkgs.runCommand "check-recomp-quit"
  {
    nativeBuildInputs = [
      pkgs.procps
      pkgs.bc
    ];
  }
  ''
    set -euo pipefail
    grace_ms=$(${graceMs})
    [ -n "$grace_ms" ] || { echo "no DEFAULT_GRACE_MS in gotg-killswitch"; exit 1; }

    # The kill switch's stop_tree: SIGTERM to the launched process and all
    # under it, then the time it takes for all of it to be gone.
    stop() {
      local mode=$1
      export HOME=$PWD/$mode FAKE_MODE=$mode
      mkdir -p "$HOME"
      ${port}/bin/FakePort &
      local top=$!
      for _ in $(seq 50); do [ -s "$HOME/port.pid" ] && break; sleep 0.1; done
      local tree="$top $(pgrep -P "$top" || true)"
      local t0 t1
      t0=$(date +%s.%N)
      kill -TERM $tree
      status=0
      wait "$top" || status=$?
      t1=$(date +%s.%N)
      took=$(echo "$t1 - $t0" | bc)
      ! kill -0 "$(cat "$HOME/port.pid")" 2>/dev/null || { echo "$mode: the port outlived its launcher"; exit 1; }
      echo "$mode: gone $took s after SIGTERM, status $status (grace $grace_ms ms)"
      [ "$(echo "$took * 1000 < $grace_ms" | bc)" = 1 ] || { echo "$mode: not gone within the grace"; exit 1; }
    }

    stop launcher
    [ "$status" = 0 ] || { echo "launcher: its own exit status was not kept"; exit 1; }

    stop game
    [ "$status" = 143 ] || { echo "game: expected 143, got $status"; exit 1; }
    [ "$(cat game/.config/Port/saves/id.bin)" = 0123456789 ] || { echo "game: the save in flight was cut short"; exit 1; }
    [ ! -e game/.config/Port/saves/id.bin.temp ] || { echo "game: ended with a .temp still there"; exit 1; }

    stop busy
    [ "$status" = 143 ]

    touch $out
  ''
