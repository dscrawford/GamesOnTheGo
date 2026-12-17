#!/usr/bin/env bash
# capture_prune.sh <gotg-stream-host> <out>: /dev/input holding node3's devices beside this pod's, then one nodes pass.
set -u
BIN="$1" OUT="$2"; T="$(mktemp -d)"
mkdir -p "$T/proc/370/fd" "$T/input"
ln -s /dev/uinput "$T/proc/370/fd/7"
mkdir -p "$T/sys/devices/virtual/input/input43/event20"; echo 13:84 >"$T/sys/devices/virtual/input/input43/event20/dev"
echo '{"370:7":"input43"}' >"$T/sysnames"
printf '99 1 0:4 / %s rw - tmpfs tmpfs rw\n' "$T" >"$T/mountinfo"
for n in event0 event3 event17 mice mouse0; do touch "$T/input/$n"; done
printf '#!%s\necho "$5:$6" >"$3"\n' "$BASH" >"$T/mknod"; chmod +x "$T/mknod"
{
echo "\$ ls /dev/input        # as #60's TEST found it: node3's own devices in the pod"
echo "  $(ls "$T/input" | sort -V | paste -sd' ')"
echo "\$ gotg-stream-host nodes   # one pass; danstick (pid 370) made input43 through /dev/uinput"
GOTG_STREAM_PROC="$T/proc" GOTG_STREAM_SYS="$T/sys" GOTG_STREAM_INPUT_DIR="$T/input" GOTG_STREAM_MKNOD="$T/mknod" \
  GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" GOTG_STREAM_MOUNTINFO="$T/mountinfo" GOTG_STREAM_NODES_ONCE=1 \
  "$BIN" nodes 2>&1 | sed "s|$T/input|/dev/input|g; s|^gotg-stream-host nodes: |  |" | grep -v publishing
echo "\$ ls /dev/input"
echo "  $(ls "$T/input" | sort -V | paste -sd' ')"
} >"$OUT"
