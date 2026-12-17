#!/usr/bin/env bash
# The real picker in the session's nested cage (pixman, mesa in software as in the pod); $MODE x11 keeps cage's DISPLAY, wayland moves it aside.
set -u
UI="$1" KS="$2" DSTICK="$3" OUT="$4" MODE="$5"
export XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
export HOME="$XDG_RUNTIME_DIR/home"; mkdir -p "$HOME/.local/state/gotg"
echo '{"version":2,"games":[{"id":"usa.donkey_kong_64","platform":"n64","title":"Donkey Kong 64","handler":"n64"},{"id":"usa.super_mario_64","platform":"n64","title":"Super Mario 64","handler":"n64"}]}' >"$HOME/.local/state/gotg/manifest.json"
printf 'output HEADLESS-1 resolution 1280x800\nseat * hide_cursor 1\ndefault_border none\n' >"$XDG_RUNTIME_DIR/sway.conf"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -c "$XDG_RUNTIME_DIR/sway.conf" >"$OUT.sway.log" 2>&1 &
SWAY=$!
for _ in $(seq 50); do ls "$XDG_RUNTIME_DIR"/wayland-? >/dev/null 2>&1 && break; sleep 0.1; done
export WAYLAND_DISPLAY="$(basename "$(ls "$XDG_RUNTIME_DIR"/wayland-? | head -1)")"
cat >"$XDG_RUNTIME_DIR/inside.sh" <<IN
#!/usr/bin/env bash
python3 "$DSTICK" --socket "\$XDG_RUNTIME_DIR/ds.sock" --join-at 4 >/dev/null 2>&1 &
if [ "$MODE" = wayland ]; then export GOTG_OVERLAY_DISPLAY="\$DISPLAY"; unset DISPLAY; fi
echo "picker env: DISPLAY=\${DISPLAY:-} WAYLAND_DISPLAY=\$WAYLAND_DISPLAY GOTG_OVERLAY_DISPLAY=\${GOTG_OVERLAY_DISPLAY:-}" >"$OUT.env"
GOTG_OVERLAY_DANSTICK_SOCKET="\$XDG_RUNTIME_DIR/ds.sock" DANSTICK_HOLD_SECONDS=1.5 "$KS" --pid \$\$ >"$OUT.overlay.log" 2>&1 &
env ${PICKER_ENV:-} GOTG_STREAM_SESSION=t GOTG_UI_FULLSCREEN=1 GOTG_UI_TRACE="$OUT.trace" "$UI/bin/gotg-ui" 2>"$OUT.picker.log"; echo "picker exit \$?" >>"$OUT.picker.log"
IN
chmod +x "$XDG_RUNTIME_DIR/inside.sh"
env ${CAGE_ENV:-} WLR_RENDERER=pixman cage -d -- "$XDG_RUNTIME_DIR/inside.sh" >"$OUT.cage.log" 2>&1 &
CAGE_PID=$!
sleep "${AT:-6}"
grim "$OUT"
kill $CAGE_PID $SWAY 2>/dev/null; wait 2>/dev/null
