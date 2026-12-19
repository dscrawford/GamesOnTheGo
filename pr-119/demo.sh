#!/usr/bin/env bash
# PR 119, before/after: that branch's sunshine.conf on an AMD Deck, and its KWin placement script in a fake KWin.
set -uo pipefail
repo="$1"; fx="$2"; t="$(mktemp -d)"
export GOTG_CONFIG_DIR=$t/conf GOTG_STATE_DIR=$t/state HOME=$t GOTG_SYS=$t/sys GOTG_PACTL=/nonexistent
mkdir -p "$GOTG_CONFIG_DIR" "$GOTG_STATE_DIR" "$GOTG_SYS/class/drm/card0/device"
echo 0x1002 >"$GOTG_SYS/class/drm/card0/device/vendor"
echo '{"name": "deck", "port": 47989, "backend": "sunshine"}' >"$GOTG_CONFIG_DIR/stream.json"
echo '{"attr": "stream-backend", "encoder": "default"}' >"$GOTG_CONFIG_DIR/stream-host.json"
export GOTG_ROOT=$repo/src/client GOTG_LIB=$repo/src/client/lib GOTG_DATA=$repo/src/client/data
source "$GOTG_LIB/all.sh"
echo '$ gotg stream host --name deck --encoder default   # AMD GPU (0x1002)'
stream_sunshine_files kwin
grep -E '^encoder =' "$(stream_sunshine_dir)/sunshine.conf" | sed 's/^/  sunshine.conf: /' | grep . ||
  echo "  sunshine.conf: (no encoder: Sunshine probes, picks Vulkan)"
echo
echo '$ GOTG game, focus on a Konsole on eDP-1   # placement script in a fake KWin'
awk '/<<JS$/{f=1;next}/^JS$/{f=0}f' "$repo/src/client/lib/stream-kwin.sh" | sed 's/\$pid/4242/; s/\$output/Virtual-gotg/' >"$t/place.js"
cat "$fx/kwin-workspace.js" "$t/place.js" "$fx/kwin-check.js" >"$t/run.js"
KWIN_DESK=1 KWIN_GAME_PID=4242 qjs --std "$t/run.js" | sed -E 's/^([^ ]+) .* active=(.*)$/  game on: \1\n  active after KWin maps it, then after gamescope asks: \2/'
rm -rf "$t"
