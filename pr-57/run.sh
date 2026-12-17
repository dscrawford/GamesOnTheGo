#!/usr/bin/env bash
# A Wolf stand-in (headless sway, pixman), the session's cage nested in it, a picker stand-in and gotg-killswitch inside.
set -u
CAGE="$1" KS="$2" DSTICK="$3" OUT="$4"
export XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
printf 'output HEADLESS-1 resolution 1280x800\nseat * hide_cursor 1\ndefault_border none\n' >"$XDG_RUNTIME_DIR/sway.conf"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 sway -c "$XDG_RUNTIME_DIR/sway.conf" >"$OUT.sway.log" 2>&1 &
SWAY=$!
for _ in $(seq 50); do ls "$XDG_RUNTIME_DIR"/wayland-* >/dev/null 2>&1 && break; sleep 0.1; done
export WAYLAND_DISPLAY="$(basename "$(ls "$XDG_RUNTIME_DIR"/wayland-? | head -1)")"
cat >"$XDG_RUNTIME_DIR/inside.sh" <<IN
#!/usr/bin/env bash
python3 "$DSTICK" --socket "\$XDG_RUNTIME_DIR/ds.sock" --join-at 2 >"$OUT.danstick.log" 2>&1 &
for _ in \$(seq 50); do [ -S "\$XDG_RUNTIME_DIR/ds.sock" ] && break; sleep 0.1; done
echo "inside cage: WAYLAND_DISPLAY=\$WAYLAND_DISPLAY DISPLAY=\$DISPLAY" >"$OUT.env"
LIBGL_DRIVERS_PATH=/nix/store/v8v8s62p2xbqq80mjc5wmr4sk15xm8iz-mesa-26.2.3/lib/dri GBM_BACKENDS_PATH=/nix/store/v8v8s62p2xbqq80mjc5wmr4sk15xm8iz-mesa-26.2.3/lib/gbm __EGL_VENDOR_LIBRARY_FILENAMES=/nix/store/v8v8s62p2xbqq80mjc5wmr4sk15xm8iz-mesa-26.2.3/share/glvnd/egl_vendor.d/50_mesa.json LD_LIBRARY_PATH=/nix/store/v8v8s62p2xbqq80mjc5wmr4sk15xm8iz-mesa-26.2.3/lib GOTG_OVERLAY_DANSTICK_SOCKET="\$XDG_RUNTIME_DIR/ds.sock" DANSTICK_HOLD_SECONDS=1.5 "$KS" --pid \$\$ >"$OUT.overlay.log" 2>&1 &
exec foot -o font=monospace:size=28 -o tweak.font-monospace-warn=no sh -c 'printf "\\n\\n   the picker (a stand-in)\\n"; sleep 30'
IN
chmod +x "$XDG_RUNTIME_DIR/inside.sh"
WLR_RENDERER=pixman cage -d -- "$XDG_RUNTIME_DIR/inside.sh" >"$OUT.cage.log" 2>&1 &
CAGE_PID=$!
sleep "${AT:-3.4}"
grim "$OUT"
kill $CAGE_PID $SWAY 2>/dev/null; wait 2>/dev/null
