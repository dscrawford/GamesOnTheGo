# Copied into tests/client of a checkout; replays the desktop's log through stream_watch.
load helper
@test "replay" {
  gotg stream host --name desk --end-after 30
  sleep 300 & SUNSHINE_PID=$!
  load_client_libs
  stream_watch "$SUNSHINE_PID" 2>/dev/null &
  sleep 0.5
  while IFS='|' read -r t line; do
    echo "[2026-12-19 $t.000]: Info: $line" >>"$GOTG_STATE_DIR/stream-sunshine.log"
    sleep 2.2
    printf '%s|%s|%s\n' "$t" "$line" "$(jq -c '{clients, armed: (.end_at != "")}' "$GOTG_STATE_DIR/stream-clients.json")" >>"$REPLAY_OUT"
  done <"$REPLAY_IN"
  kill "$SUNSHINE_PID"
}
