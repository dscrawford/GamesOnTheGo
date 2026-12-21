#!/usr/bin/env bash
# shot.sh <frame.bin> <out.png> [table]: the PR's packaged painter over headless sway, captured with grim.
set -euo pipefail
. "$(dirname "$0")/paths.env"
KS=/nix/store/0532hr3gcwqzrjj1xxx89z603lj3d7hz-gotg-killswitch-0.3.0/bin/gotg-killswitch
export __EGL_VENDOR_LIBRARY_DIRS=$mesa/share/glvnd/egl_vendor.d LIBGL_DRIVERS_PATH=$mesa/lib/dri GBM_BACKENDS_PATH=$mesa/lib/gbm
export LD_LIBRARY_PATH=$libglvnd/lib:$mesa/lib LIBGL_ALWAYS_SOFTWARE=1
run="$(mktemp -d)"; chmod 700 "$run"
export XDG_RUNTIME_DIR="$run" WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 WLR_HEADLESS_OUTPUTS=1
printf 'output HEADLESS-1 resolution 1280x800 bg #2a3340 solid_color\ndefault_border none\n' >"$run/sway.conf"
"$sway/bin/sway" -c "$run/sway.conf" >"$run/sway.log" 2>&1 &
sway_pid=$!
for _ in $(seq 50); do ls "$run"/wayland-? >/dev/null 2>&1 && break; sleep 0.1; done
export WAYLAND_DISPLAY="$(basename "$(ls "$run"/wayland-? | head -1)")"
(cat "$1"; sleep 5) | GOTG_SETTINGS="${3:-}" "$KS" --paint 2>"$run/paint.log" &
sleep 3.5
"$grim/bin/grim" "$2"
sleep 2; kill "$sway_pid" 2>/dev/null || true
cat "$run/paint.log" >&2
