#!/usr/bin/env bash
# scenario.sh <gotg-stream-host> <stub.py> <out>: a game streams; at 2 s its client leaves (Wolf pauses it);
# the beat (heartbeat 1 s here, 60 s on node3) is followed for 8 s. Each POST /stream/hosts: "<t> <busy>".
set -u
BIN="$1" STUB="$2" OUT="$3"
T="$(mktemp -d)"
export LOG="$T/log" GOTG_STREAM_HOST_TOKEN_FILE="$T/token" GOTG_STREAM_USER=alice XDG_RUNTIME_DIR="$T/run"
export GOTG_STREAM_SHARED="$T/shared" GOTG_STREAM_HOME="$T/home" GOTG_STREAM_INPUT_DIR="$T/input"
export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=1 GOTG_STREAM_END_AFTER=30
echo tok >"$T/token"; touch "$LOG" "$T/events"; mkdir -p "$XDG_RUNTIME_DIR" "$T/shared/gotg-stream-host/busy.d" "$T/home"
printf 'streaming n64/usa.zelda\n' >"$T/shared/gotg-stream-host/busy"
printf 'streaming n64/usa.zelda\nn64/usa.zelda\n' >"$T/shared/gotg-stream-host/busy.d/alice-stream-000000"
PORT=$((20000 + RANDOM % 9000)); export GOTG_SERVICE_URL="http://127.0.0.1:$PORT"
pids=()
python3 "$STUB" "$LOG" service "$PORT" & pids+=($!)
STUB_EVENTS="$T/events" STUB_WOLF_SESSIONS='[{"client_id":"8","client_ip":"127.0.0.1","app_id":"2"}]' \
  python3 "$STUB" "$LOG" wolf "$XDG_RUNTIME_DIR/wolf.sock" & pids+=($!)
python3 "$STUB" "$LOG" serverinfo 52989 & pids+=($!)
sleep 1
"$BIN" inputs 2>/dev/null & pids+=($!)
( tail -n +1 -F "$LOG" 2>/dev/null | while IFS= read -r line; do printf '%s %s\n' "$(date +%s.%N)" "$line"; done >"$T/stamped" ) &
start=$(date +%s.%N)
"$BIN" beat 2>/dev/null & pids+=($!)
sleep 2
printf 'event: wolf::core::events::PauseStreamEvent\ndata: {"session_id":8}\n\n' >"$T/events"
sleep 6
kill "${pids[@]}" 2>/dev/null; pkill -P $$ 2>/dev/null
sleep 0.3
while read -r t json; do
  jq -r --arg t "$(awk -v a="$t" -v b="$start" 'BEGIN { printf "%.1f", a - b }')" \
    'select(.method == "POST" and .path == "/stream/hosts") | "\($t)\t\(.body | fromjson | .busy)"' <<<"$json"
done <"$T/stamped" >"$OUT"
pkill -f "tail -n +1 -F $LOG" 2>/dev/null
