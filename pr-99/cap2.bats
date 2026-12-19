deaf_launch_closed() {
  local session="$1"
  gotg stream request desk "$GAME"
  CLOSED_ID="$output"
  export GOTG_PROC=/proc GOTG_STREAM_GAME_GRACE=8 SESSION="$TEST_TMP/play-session"
  mkdir -p "$SESSION" "$TEST_TMP/helpers"
  ln -sf "$(command -v bash)" "$TEST_TMP/helpers/xdg-screensaver"
  make_stub "$BACKEND/bin/gamescope" \
    'bash -c '"'"'trap "" TERM; python3 -c "import signal, time; signal.signal(signal.SIGTERM, signal.SIG_DFL); time.sleep(300)" & echo $! >"$SESSION/game.pid"; "'"$TEST_TMP"'/helpers/xdg-screensaver" -c "trap \"\" TERM; while :; do sleep 0.1; done" & wait'"'"' &' \
    'echo $! >"'"$TEST_TMP"'/wrapper.pid"' \
    'wait'
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 10 request_is "$CLOSED_ID" playing
  wait_for 5 test -s "$SESSION/game.pid"
  wait_for 5 test -s "$TEST_TMP/wrapper.pid"
  local wrapper emu
  wrapper="$(cat "$TEST_TMP/wrapper.pid")" emu="$(cat "$SESSION/game.pid")"
  GOTG_STREAM_SESSION="g$CLOSED_ID" GOTG_SESSION_DIR="$session" \
    bash -c 'exec -a /x/libexec/gotg-killswitch bash -c "trap \"kill $2; exit 0\" USR1; while :; do sleep 0.1; done" _ --pid "$1" "$2"' _ "$wrapper" "$emu" &
  local ks=$!
  sleep 0.5
  kill -TERM "$game_pid"
  wait_for 20 gone "$game_pid"
  kill "$ks" 2>/dev/null || true
}

@test "zz2 idle picker" {
  mkdir -p "$VIZ_OUT"
  fake_sunshine_api
  gotg stream host --name desk
  live_session s1
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  SECONDS=0
  for i in $(seq 1 60); do gone "$SESSION_PID" && break; sleep 0.5; done
  { cat "$TEST_TMP/watch.err"; if gone "$SESSION_PID"; then echo "picker app closed after ${SECONDS} s"; else echo "picker app still running after ${SECONDS} s"; fi; } >"$VIZ_OUT/picker.txt"
  stop_watcher
  kill "$SESSION_PID" 2>/dev/null || true
}

@test "zz3 close" {
  mkdir -p "$VIZ_OUT"
  game_host
  deaf_launch_closed ""
  grep -v 'claimed for\|in gamescope on' "$TEST_TMP/game.err" >"$VIZ_OUT/close.txt"
}
