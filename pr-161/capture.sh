#!/usr/bin/env bash
# <checkout>: what a docked `gotg stream play` hands Moonlight and logs, from that checkout's client.
set -uo pipefail
repo="$1"
t="$(mktemp -d)"
export GOTG_BIN="$repo/src/client/bin/gotg" GOTG_STATE_DIR="$t/state" GOTG_CONFIG_DIR="$t/config" XDG_RUNTIME_DIR="$t/run"
export GOTG_SYS="$t/sys" GOTG_MOONLIGHT="$t/moonlight" GOTG_TAILSCALE="$t/tailscale" GOTG_STREAM_PING_COUNT=2 NO_COLOR=1
mkdir -p "$GOTG_STATE_DIR" "$XDG_RUNTIME_DIR" "$GOTG_SYS/class/drm/card0-eDP-1" "$GOTG_SYS/class/drm/card0-DP-1"
echo connected >"$GOTG_SYS/class/drm/card0-eDP-1/status"
echo connected >"$GOTG_SYS/class/drm/card0-DP-1/status"
line="net latency: 31 ms | packet loss: 0.00% | fps: 59.9"
grep -q 'decode: %.2f ms' "$repo/nix/patches/moonlight-stats-log.patch" &&
  line="$line | host: 5.8 ms | decode: 0.45 ms | queue: 0.12 ms | render: 15.90 ms"
printf '#!/usr/bin/env bash\necho "moonlight $*" >&3\necho "00:00:02 - SDL Info (0): Video stream is 1920x1080x60 (format 0x100)"\necho "00:00:04 - SDL Info (0): %s"\n' "$line" >"$GOTG_MOONLIGHT"
printf '#!/usr/bin/env bash\necho "pong from desk (100.122.87.62) via DERP(fra) in 87ms"\n' >"$GOTG_TAILSCALE"
chmod +x "$GOTG_MOONLIGHT" "$GOTG_TAILSCALE"
source "$repo/tests/client/helper.bash" 2>/dev/null || true
load_client_libs
stream_moonlight() { printf '%s' "$GOTG_MOONLIGHT"; }
echo '$ gotg stream play desk n64/usa.zelda    # docked to the TV, desk at 100.122.87.62'
{
  ! declare -F stream_tailnet_route >/dev/null || stream_tailnet_route 100.122.87.62
  stream_play_moonlight 100.122.87.62:47989 1920x1080 60 20000
} 3>&1 2>&1 | sed -e "s|$t/[^ ]*||g" -e 's|XDG_CONFIG_HOME= ||'
echo "\$ tail -n 1 ~/.local/state/gotg/stream-client.log"
tail -n 1 "$(stream_client_log)"
rm -rf "$t"
