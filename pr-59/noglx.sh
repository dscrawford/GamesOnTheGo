#!/usr/bin/env bash
# The real picker on an X server with no GLX, as cage's Xwayland on node3 is.
set -u
UI="$1" OUT="$2"
export XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
export HOME="$XDG_RUNTIME_DIR/home"; mkdir -p "$HOME/.local/state/gotg"
echo '{"version":2,"games":[{"id":"usa.donkey_kong_64","platform":"n64","title":"Donkey Kong 64","handler":"n64"},{"id":"usa.super_mario_64","platform":"n64","title":"Super Mario 64","handler":"n64"}]}' >"$HOME/.local/state/gotg/manifest.json"
Xvfb :41 -screen 0 1280x800x24 -extension GLX >/dev/null 2>&1 &
X=$!
sleep 1
unset WAYLAND_DISPLAY
DISPLAY=:41 GOTG_UI_FULLSCREEN=1 GOTG_UI_TRACE="$OUT.trace" timeout 6 "$UI/bin/gotg-ui" >"$OUT.log" 2>&1
echo "picker exit: $?" >>"$OUT.log"
kill $X; wait 2>/dev/null
