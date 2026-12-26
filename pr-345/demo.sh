#!/usr/bin/env bash
# demo.sh [preload.so]: a headless sway gets the session's SIGTERM, then is asked over IPC to exit.
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 XDG_RUNTIME_DIR=$(mktemp -d)
cfg=$(mktemp); : >"$cfg"
if [ -n "${1:-}" ]; then LD_PRELOAD=$1 "$SWAY" -c "$cfg" >/dev/null 2>&1 & else "$SWAY" -c "$cfg" >/dev/null 2>&1 & fi
pid=$!; for _ in $(seq 50); do ls "$XDG_RUNTIME_DIR"/sway-ipc.* >/dev/null 2>&1 && break; sleep 0.1; done
export SWAYSOCK=$(ls "$XDG_RUNTIME_DIR"/sway-ipc.*)
alive() { kill -0 $pid 2>/dev/null && echo "sway running" || echo "sway GONE"; }
echo "$ sway up: $(alive)"
echo "$ kill -TERM sway   # the stop signals every process at once"; kill -TERM $pid; sleep 1; echo "  -> $(alive)"
echo "$ swaymsg exit      # the session, after the games have gone"; if swaymsg -t get_version >/dev/null 2>&1; then swaymsg exit >/dev/null 2>&1; echo "  asked sway to exit"; else echo "  no sway to ask"; fi; sleep 1; echo "  -> $(alive)"
kill -9 $pid 2>/dev/null; true
