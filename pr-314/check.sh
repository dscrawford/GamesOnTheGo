#!/usr/bin/env bash
# gotg's real stream_capture_pin against a real PipeWire with no saved state.
#   pin.sh <stream-game.sh> <sink Sunshine makes default>
set -u
export XDG_RUNTIME_DIR=$(mktemp -d) HOME=$(mktemp -d)
export XDG_CONFIG_HOME=$HOME/.config XDG_STATE_HOME=$HOME/.state
dbus-daemon --session --address="unix:path=$XDG_RUNTIME_DIR/bus" --fork >/dev/null
export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
pipewire >/dev/null 2>&1 & sleep 1; wireplumber >/dev/null 2>&1 & sleep 1; pipewire-pulse >/dev/null 2>&1 & sleep 2
for s in desk gotg-stream sink-sunshine-stereo; do pactl load-module module-null-sink sink_name=$s >/dev/null; done
sleep 1
where() { pactl -f json list source-outputs | jq -r --argjson s "$(pactl -f json list sources)" '.[] | .source as $i | (.properties["application.name"] + " records " + ($s[] | select(.index == $i) | .name))' | sort | paste -sd';'; }
say() { printf '%-34s default %-12s %s\n' "$1" "$(pactl get-default-sink)" "$(where)"; }
pactl set-default-sink desk; sleep 0.5
pactl set-default-sink "$2"; sleep 0.5
parec -d gotg-stream.monitor --client-name=sunshine >/dev/null 2>&1 & a=$!
parec -d desk.monitor --client-name=obs >/dev/null 2>&1 & b=$!
sleep 1
say "Sunshine took the default:"
pactl set-default-sink desk; sleep 1.5
say "gotg gave the desk its sink back:"
STREAM_SINK=gotg-stream; stream_pactl() { command -v pactl; }; warn() { echo "warn: $*"; }
stream_sink_have() { pactl list short sinks | grep -qw "$STREAM_SINK"; }
eval "$(sed -n '/^stream_capture_pin() {/,/^}/p' "$1")"
if declare -F stream_capture_pin >/dev/null; then
  stream_capture_pin "$2"; sleep 1
  say "gotg pinned the recording:"
else
  say "(this gotg has no pin):"
fi
pactl set-default-sink "$2"; sleep 0.5; pactl set-default-sink desk; sleep 1.5
say "the default swapped once more:"
kill $a $b %1 %2 %3 2>/dev/null; exit 0
