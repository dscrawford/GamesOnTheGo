#!/usr/bin/env bash
# The session as on node3: Wolf's own compositor (gst-wayland-display 016b4fc, software) streaming 1280x800,
# the session's nested cage on it, the picker and the killswitch inside. Frames land as PNGs in $OUT.
set -u
PLUGIN="$1" UI="$2" KS="$3" DSTICK="$4" OUT="$5" EXTRA="${6:-}"
mkdir -p "$OUT"; rm -f "$OUT"/*
export XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
export HOME="$XDG_RUNTIME_DIR/home"; mkdir -p "$HOME/.local/state/gotg"
echo '{"version":2,"games":[{"id":"usa.donkey_kong_64","platform":"n64","title":"Donkey Kong 64","handler":"n64"},{"id":"usa.super_mario_64","platform":"n64","title":"Super Mario 64","handler":"n64"}]}' >"$HOME/.local/state/gotg/manifest.json"
LD_LIBRARY_PATH="${WOLF_GL:-}" __EGL_VENDOR_LIBRARY_FILENAMES="${WOLF_EGL_VENDOR:-}" LIBGL_ALWAYS_SOFTWARE=1 GST_PLUGIN_PATH="$PLUGIN:${GST_MORE:-}" gst-launch-1.0 -q waylanddisplaysrc render-node=software ! 'video/x-raw,format=RGBx,width=1280,height=800,framerate=10/1' \
  ! videorate ! 'video/x-raw,framerate=2/1' ! videoconvert ! pngenc ! multifilesink location="$OUT/f%04d.png" >"$OUT/wolf.log" 2>&1 &
WOLF=$!
for _ in $(seq 100); do ls "$XDG_RUNTIME_DIR"/wayland-? >/dev/null 2>&1 && break; sleep 0.1; done
export WAYLAND_DISPLAY="$(basename "$(ls "$XDG_RUNTIME_DIR"/wayland-? | head -1)")"
echo "wolf socket: $WAYLAND_DISPLAY" >"$OUT/env"
cat >"$XDG_RUNTIME_DIR/inside.sh" <<IN
#!/usr/bin/env bash
$EXTRA
${NOKEEP:+#}xprop -display "\$DISPLAY" -root -spy >/dev/null 2>&1 &
python3 "$DSTICK" --socket "\$XDG_RUNTIME_DIR/ds.sock" --join-at 4 >/dev/null 2>&1 &
export GOTG_OVERLAY_DISPLAY="\$DISPLAY"; unset DISPLAY
echo "picker env: WAYLAND_DISPLAY=\$WAYLAND_DISPLAY GOTG_OVERLAY_DISPLAY=\$GOTG_OVERLAY_DISPLAY" >>"$OUT/env"
GOTG_STREAM_SESSION=t GOTG_OVERLAY_DANSTICK_SOCKET="\$XDG_RUNTIME_DIR/ds.sock" DANSTICK_HOLD_SECONDS=1.5 "$KS" --pid \$\$ --overlay-only --quiet >"$OUT/overlay.log" 2>&1 &
GOTG_FOREIGN_GL=1 LIBGL_ALWAYS_SOFTWARE=1 GOTG_STREAM_SESSION=t GOTG_UI_FULLSCREEN=1 exec "$UI/bin/gotg-ui" 2>"$OUT/picker.log"
IN
chmod +x "$XDG_RUNTIME_DIR/inside.sh"
GAMESCOPE_WIDTH=1280 GAMESCOPE_HEIGHT=800 WLR_RENDERER=pixman timeout ${CAGE_FOR:-25} cage -d -- "$XDG_RUNTIME_DIR/inside.sh" >"$OUT/cage.log" 2>&1
kill $WOLF 2>/dev/null; wait 2>/dev/null
