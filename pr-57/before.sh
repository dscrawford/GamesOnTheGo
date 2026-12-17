#!/usr/bin/env bash
# Wolf's shape: one compositor with neither layer-shell nor Xwayland (cage built without it); the picker stand-in and gotg-killswitch on it.
set -u
KS="$1" DSTICK="$2" OUT="$3"
export XDG_RUNTIME_DIR="$(mktemp -d)"; chmod 700 "$XDG_RUNTIME_DIR"
cat >"$XDG_RUNTIME_DIR/inside.sh" <<IN
#!/usr/bin/env bash
python3 "$DSTICK" --socket "\$XDG_RUNTIME_DIR/ds.sock" --join-at 2 >/dev/null 2>&1 &
for _ in \$(seq 50); do [ -S "\$XDG_RUNTIME_DIR/ds.sock" ] && break; sleep 0.1; done
unset DISPLAY
GOTG_OVERLAY_DANSTICK_SOCKET="\$XDG_RUNTIME_DIR/ds.sock" DANSTICK_HOLD_SECONDS=1.5 "$KS" --pid \$\$ >"$OUT.overlay.log" 2>&1 &
(sleep 3.4; grim "$OUT") &
exec foot -o font=monospace:size=28 -o tweak.font-monospace-warn=no sh -c 'printf "\\n\\n   the picker (a stand-in)\\n"; sleep 5'
IN
chmod +x "$XDG_RUNTIME_DIR/inside.sh"
WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 timeout 8 cage -- "$XDG_RUNTIME_DIR/inside.sh" >"$OUT.cage.log" 2>&1
