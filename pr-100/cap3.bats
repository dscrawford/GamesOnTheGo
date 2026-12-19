# A launch shaped as on the desktop, closed. The wrapper the kill switch
# watches is deaf to SIGTERM; under it the environment's launcher script
# (game.pid) runs the emulator beside a tee; the emulator quits when asked but
# has a child of its own (xdg-screensaver), deaf too, as ares had.
# <session dir or "">: where gotg-play wrote game.pid, per the kill switch's environment.
deaf_launch_closed() {
  local session="$1" h="$TEST_TMP/helpers"
  gotg stream request desk "$GAME"
  CLOSED_ID="$output"
  export GOTG_PROC=/proc GOTG_STREAM_GAME_GRACE=8 SESSION="$TEST_TMP/play-session" HELPERS="$h"
  mkdir -p "$SESSION" "$h"
  ln -sf "$(command -v bash)" "$h/xdg-screensaver"
  printf '%s\n' "#!$(command -v bash)" \
    'trap "" TERM' \
    'python3 -c "import os, signal, subprocess, time; signal.signal(signal.SIGTERM, signal.SIG_DFL); subprocess.Popen([os.environ[\"HELPERS\"] + \"/xdg-screensaver\", \"-c\", \"trap \\\"\\\" TERM; while :; do sleep 0.1; done\"]); time.sleep(300)" &' \
    'sleep 300 | tee /dev/null &' \
    'wait' >"$h/ares-launcher"
  chmod +x "$h/ares-launcher"
  make_stub "$BACKEND/bin/gamescope" \
    'bash -c '"'"'trap "" TERM; "$HELPERS/ares-launcher" & echo $! >"$SESSION/game.pid"; wait'"'"' &' \
    'echo $! >"'"$TEST_TMP"'/wrapper.pid"' \
    'wait'
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 10 request_is "$CLOSED_ID" playing
  wait_for 5 test -s "$SESSION/game.pid"
  wait_for 5 test -s "$TEST_TMP/wrapper.pid"
  sleep 0.5
  local wrapper
  wrapper="$(cat "$TEST_TMP/wrapper.pid")"
  GOTG_STREAM_SESSION="g$CLOSED_ID" GOTG_SESSION_DIR="$session" \
    bash -c 'exec -a /x/libexec/gotg-killswitch bash -c "trap \"exit 0\" USR1; while :; do sleep 0.1; done" _ --pid "$1"' _ "$wrapper" &
  local ks=$!
  sleep 0.5
  kill -TERM "$game_pid"
  wait_for 20 gone "$game_pid"
  kill "$ks" 2>/dev/null || true
}

@test "zz4 close" {
  mkdir -p "$VIZ_OUT"
  game_host
  deaf_launch_closed "$TEST_TMP/play-session"
  grep -v 'claimed for\|in gamescope on\|saves not pushed' "$TEST_TMP/game.err" | sed "s|$TEST_TMP|\$TMP|g" >"$VIZ_OUT/close.txt"
}
