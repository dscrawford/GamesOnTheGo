#!/usr/bin/env bash
# Plasma host, before/after: the client's own functions, as `gotg stream run` and `prep` call them, over a stub KWin.
set -uo pipefail
repo="$1"; t="$(mktemp -d)"
export GOTG_CONFIG_DIR=$t/conf GOTG_STATE_DIR=$t/state XDG_DATA_HOME=$t/share HOME=$t
export XDG_CURRENT_DESKTOP=KDE WAYLAND_DISPLAY=wayland-0 GOTG_SETSID=$t/setsid GOTG_BUSCTL=$t/busctl GOTG_KSCREEN_DOCTOR=/nonexistent GOTG_PACTL=/nonexistent
mkdir -p "$GOTG_CONFIG_DIR" "$GOTG_STATE_DIR/stream/bin" "$t/env"
echo '{"name": "deck", "port": 47989, "backend": "sunshine"}' >"$GOTG_CONFIG_DIR/stream.json"
for p in sunshine gamescope; do printf '#!/bin/sh\n' >"$GOTG_STATE_DIR/stream/bin/$p"; done
printf '#!/bin/sh\nexec "$@"\n' >"$t/setsid"; printf '#!/bin/sh\n' >"$t/busctl"
cat >"$GOTG_STATE_DIR/stream/bin/gotg-kwin-output" <<'H'
#!/usr/bin/env bash
case "$1" in check) ;; hold) echo "ready Virtual-$2"; exec sleep 30 ;; esac
H
[[ -f "$repo/src/client/lib/stream-kwin.sh" ]] || rm "$GOTG_STATE_DIR/stream/bin/gotg-kwin-output"
chmod +x "$GOTG_STATE_DIR/stream/bin/"* "$t/setsid" "$t/busctl"
for e in n64 gba gamecube; do : >"$t/env/$e.nix"; done
export GOTG_ROOT=$repo/src/client GOTG_LIB=$repo/src/client/lib GOTG_ENV_DIR=$t/env GOTG_DATA=$repo/src/client/data
source "$GOTG_LIB/all.sh"
echo '$ gotg stream run        # in Plasma, on the Deck'
stream_headless_make 2>&1 | sed 's/^/  /'
capture="$(stream_capture)"; stream_sunshine_files "$capture"
grep -E '^(capture|output_name) =' "$(stream_sunshine_dir)/sunshine.conf" | sed 's/^/  sunshine.conf: /'
[[ -n "$(grep -E '^output_name' "$(stream_sunshine_dir)/sunshine.conf")" ]] || echo "  sunshine.conf: (no output_name)"
echo "  registry platforms: $(stream_platforms | jq -c .)"
cp "$(stream_sunshine_dir)/sunshine.conf" "$(stream_running_conf)"
echo
echo '$ gotg stream prep --game   # Sunshine, a 1280x800 client connecting'
SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 bash -c 'source "$GOTG_LIB/all.sh"; stream_screen_ready' 2>&1 | sed 's/^/  /'
if [[ -f "$GOTG_STATE_DIR/stream-kwin-output.log" ]]; then sed 's/^/  holder: /' "$GOTG_STATE_DIR/stream-kwin-output.log"; else echo "  (nothing made: Sunshine captures what the portal picks, the Deck's panel)"; fi
echo "  game refused?: $(stream_game_refusal gba/usa.x "" deck | sed 's/^$/no/')"
stream_headless_disable 2>/dev/null; rm -rf "$t"
