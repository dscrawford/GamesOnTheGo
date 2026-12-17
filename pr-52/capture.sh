#!/usr/bin/env bash
# capture.sh <gotg-stream-host> <stub.py> <out>: the three failures of 2026-12-17, against the test stubs.
set -u
BIN="$1" STUB="$2" OUT="$3"
T="$(mktemp -d)"; cd "$T"
export LOG="$T/req.jsonl" SESSION_OUT="$T/session" XDG_RUNTIME_DIR="$T/run" GOTG_CALLS="$T/calls"
export GOTG_STREAM_USER=dscrawford GOTG_STREAM_HOST_TOKEN_FILE="$T/token" HOME="$T/root" GOTG_STREAM_HOME="$T/pvc-home"
mkdir -p "$XDG_RUNTIME_DIR" "$HOME" "$GOTG_STREAM_HOME"; echo tok >"$T/token"; touch "$LOG"
P=$((20000 + RANDOM % 9000)); export GOTG_SERVICE_URL="http://127.0.0.1:$P"
python3 "$STUB" "$LOG" service "$P" & S=$!
python3 "$STUB" "$LOG" wolf "$XDG_RUNTIME_DIR/wolf.sock" & W=$!
sleep 0.7
sh_() { sed "s|$T|.|g"; }
{
echo '$ gotg-stream-host session        # 1. the catalog'
"$BIN" session 2>&1 | sh_
home="$(sed -n 's/^HOME=//p' "$SESSION_OUT")"
echo "  picker's HOME: $(sed "s|$T|.|g" <<<"$home")"
if [ -s "$home/.local/state/gotg/manifest.json" ]; then echo "  catalog: $(sed "s|$T|.|g" <<<"$home")/.local/state/gotg/manifest.json"; else echo "  catalog: none -> picker exits 2"; fi
echo "  netrc-file for Nix: $(sed -n 's/^netrc-file = //p' "$SESSION_OUT" | sh_ | grep . || echo none)"
echo
echo '$ gotg-stream-host wolf           # 2. the encoder'
printf '#!/bin/sh\necho "  Wolf starts with GST_CUDA_NVRTC_LIBNAME=${GST_CUDA_NVRTC_LIBNAME:-(unset): no cudaconvertscale, x265}"\n' >"$T/ep"; chmod +x "$T/ep"
WOLF_ENTRYPOINT="$T/ep" "$BIN" wolf 2>&1 | sed 's|/nix/store/[a-z0-9]*-|/nix/store/…-|g'
echo
echo '$ gotg-stream-host inputs         # 3. the pad (Wolf plugs one pad it found no nodes for)'
kill $W; rm -f "$XDG_RUNTIME_DIR/wolf.sock"
printf 'event: wolf::core::events::PlugDeviceEvent\ndata: {"session_id":"1","udev_events":[],"udev_hw_db_entries":[]}\n\n' >"$T/ev"
STUB_EVENTS="$T/ev" python3 "$STUB" "$LOG" wolf "$XDG_RUNTIME_DIR/wolf.sock" & W=$!
sleep 0.7
GOTG_STREAM_INPUT_DIR="$T/input" timeout 2 "$BIN" inputs 2>&1 | sh_ | awk '!seen[$0]++'
n="$(grep -c clients/settings "$LOG")"
echo "  Wolf told to make Xbox pads: $([ "$n" -gt 0 ] && jq -r 'select(.path=="/api/v1/clients/settings") | .body | fromjson | "client \(.client_id): \(.settings.controllers_override | length) slots \(.settings.controllers_override|unique|join(","))"' "$LOG" | head -1 || echo no, Deck gets a DualSense over uhid)"
} >"$OUT" 2>&1
kill $S $W 2>/dev/null; wait 2>/dev/null
