#!/usr/bin/env bash
# capture_nodes.sh <gotg-stream-host> <stub.py> <out>: the Deck's pad (0:0 in Wolf's event) and danstick's clones.
set -u
BIN="$1" STUB="$2" OUT="$3"; T="$(mktemp -d)"
export LOG="$T/req.jsonl" XDG_RUNTIME_DIR="$T/run" GOTG_STREAM_SYS="$T/sys" GOTG_STREAM_INPUT_DIR="$T/input"
mkdir -p "$XDG_RUNTIME_DIR" "$T/input"; touch "$LOG"
for n in event18:13:82 js0:13:0; do IFS=: read -r a b c <<<"$n"; mkdir -p "$T/sys/class/input/$a"; echo "$b:$c" >"$T/sys/class/input/$a/dev"; done
mkdir -p "$T/proc/10/fd"; for i in 1 2 3 4; do ln -s /dev/uinput "$T/proc/10/fd/$((4 + i))"; e=$((18 + i)); mkdir -p "$T/sys/devices/virtual/input/input$((40 + i))/event$e" "$T/sys/devices/virtual/input/input$((40 + i))/js$i"; echo "13:$((64 + e))" >"$T/sys/devices/virtual/input/input$((40 + i))/event$e/dev"; echo "13:$i" >"$T/sys/devices/virtual/input/input$((40 + i))/js$i/dev"; done
echo '{"10:5":"input41","10:6":"input42","10:7":"input43","10:8":"input44"}' >"$T/sysnames"
printf '#!%s\necho "$5:$6" >"$3"\n' "$BASH" >"$T/mknod"; chmod +x "$T/mknod"
printf 'event: wolf::core::events::PlugDeviceEvent\ndata: {"session_id":"1","udev_events":[{"DEVNAME":"/dev/input/event18","MAJOR":"0","MINOR":"0"},{"DEVNAME":"/dev/input/js0","MAJOR":"0","MINOR":"0"}]}\n\n' >"$T/ev"
STUB_EVENTS="$T/ev" python3 "$STUB" "$LOG" wolf "$XDG_RUNTIME_DIR/wolf.sock" & W=$!
sleep 0.7
{
echo '$ gotg-stream-host inputs    # Wolf plugs the Deck pad; its event says 0:0'
GOTG_STREAM_MKNOD="$T/mknod" timeout 2 "$BIN" inputs 2>&1 | sed "s|$T|.|g" | grep -E "add|not made" | sed 's/^gotg-stream-host: //' | awk '!seen[$0]++'
echo
echo '$ gotg-stream-host nodes     # danstick made 4 clones through /dev/uinput (pid 10)'
GOTG_STREAM_PROC="$T/proc" GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" GOTG_STREAM_MKNOD="$T/mknod" GOTG_STREAM_NODES_ONCE=1 \
  timeout 2 "$BIN" nodes 2>&1 | sed "s|$T|.|g" | grep -v publishing | sed 's/^gotg-stream-host nodes: //;s/unknown command: nodes.*/(no such command: clones get no nodes)/;s/^gotg-stream-host: //' | sort -V -k2
echo
echo "\$ ls -l /dev/input           # what the picker can open"
for f in $(ls "$T/input" | sort -V); do printf '  %-8s %s\n' "$f" "$(cat "$T/input/$f")"; done
[ -n "$(ls "$T/input")" ] || echo "  (empty)"
} >"$OUT" 2>&1
kill $W; wait 2>/dev/null
