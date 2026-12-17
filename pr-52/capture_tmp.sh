#!/usr/bin/env bash
# capture_tmp.sh <gotg-stream-host> <stub.py> <out>: a sweep and a heartbeat with no temporary directory.
set -u
BIN="$1" STUB="$2" OUT="$3"; T="$(mktemp -d)"
export LOG="$T/req.jsonl" GOTG_STREAM_USER=dscrawford GOTG_STREAM_HOST_TOKEN_FILE="$T/token" XDG_RUNTIME_DIR="$T/run"
echo tok >"$T/token"; touch "$LOG"; mkdir -p "$XDG_RUNTIME_DIR"
P=$((20000 + RANDOM % 9000)); export GOTG_SERVICE_URL="http://127.0.0.1:$P"
STUB_SESSIONS='["dscrawford-stream-e5aaeb"]' python3 "$STUB" "$LOG" service "$P" & S=$!
python3 "$STUB" "$LOG" serverinfo 47989 & I=$!
sleep 0.7
{
echo '$ TMPDIR=/nonexistent gotg-stream-host sweep     # as seed runs it'
TMPDIR=/nonexistent "$BIN" sweep 2>&1 | sed "s|$T|.|g"
echo
echo '$ TMPDIR=/nonexistent gotg-stream-host beat      # first beat'
GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=5 TMPDIR=/nonexistent timeout 2 "$BIN" beat 2>&1 | sed "s|$T|.|g"
echo
echo "  service saw: $(jq -r '"\(.method) \(.path)"' "$LOG" | paste -sd, - | sed 's/,/, /g' | grep . || echo nothing)"
} >"$OUT" 2>&1
kill $S $I; wait 2>/dev/null
