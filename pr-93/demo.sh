#!/usr/bin/env bash
# Usage: demo.sh <checkout>. A Quit session's leftovers, then `gotg stream undo`.
# Grace shortened to 2 s (GOTG_STREAM_LEFTOVER_WAIT); a real host waits 10 s.
set -u
tree="$1"; t="$(mktemp -d)"
export GOTG_CONFIG_DIR="$t/c" GOTG_STATE_DIR="$t/s" GOTG_PROC="$t/proc" GOTG_SWAYMSG="$t/none" GOTG_STREAM_LEFTOVER_WAIT=2
mkdir -p "$GOTG_CONFIG_DIR" "$GOTG_STATE_DIR" "$GOTG_PROC"
printf '#!/bin/sh\ntrue\n' >"$t/session"; chmod +x "$t/session"
export GOTG_STREAM_SESSION_BIN="$t/session"
[[ "$tree" == *master* ]] && export GOTG_STREAM_SESSION="$t/session"
mk() { # name [deaf]
  mkdir -p "$t/bin"
  if [[ -n "${2:-}" ]]; then printf "#!%s\ntrap \"\" TERM\nwhile :; do sleep 0.2; done\n" "$BASH" >"$t/bin/$1"
  else printf "#!%s\nwhile :; do sleep 0.2; done\n" "$BASH" >"$t/bin/$1"; fi
  chmod +x "$t/bin/$1"; "$t/bin/$1" >/dev/null 2>&1 & disown
  local pid=$!; pids+=("$pid"); mkdir -p "$GOTG_PROC/$pid"
  printf "%s\0" "$1" >"$GOTG_PROC/$pid/cmdline"; printf "GOTG_STREAM_SESSION=s4127\0" >"$GOTG_PROC/$pid/environ"
}
pids=(); mk ares; mk gamescope deaf; mk gotg-killswitch
sleep 0.3
echo '# Moonlight: Quit. Sunshine has closed the picker (s4127); its game group remains.'
echo '$ gotg stream undo'
"$tree/src/client/bin/gotg" stream undo 2>&1
sleep 0.3
echo "\$ ps -o pid,args -p ${pids[*]}"
out="$(ps -o pid=,args= -p "$(IFS=,; echo "${pids[*]}")" | sed "s|/.*/bin/||; s|^ *[^ ]*bash ||")"; [[ -n "$out" ]] && echo "$out" || echo "(nothing: the session left no process behind)"
kill -9 "${pids[@]}" 2>/dev/null; rm -rf "$t"
