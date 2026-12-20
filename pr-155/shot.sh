#!/usr/bin/env bash
# shot.sh <frame kind> <out.png> [WxH]: the painter over a headless sway, captured with grim.
set -euo pipefail
export __EGL_VENDOR_LIBRARY_DIRS=/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/share/glvnd/egl_vendor.d LIBGL_DRIVERS_PATH=/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/lib/dri GBM_BACKENDS_PATH=/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/lib/gbm LD_LIBRARY_PATH=/nix/store/x7d1v0lbqayqnikicyfcx049p8b8c3sk-libglvnd-1.7.0/lib:/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/lib LIBGL_ALWAYS_SOFTWARE=1
kind="$1" out="$2" size="${3:-1280x800}"
run="$(mktemp -d)"; chmod 700 "$run"
export XDG_RUNTIME_DIR="$run" WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 WLR_HEADLESS_OUTPUTS=1
cat >"$run/sway.conf" <<CONF
output HEADLESS-1 resolution $size bg #2a3340 solid_color
default_border none
CONF
sway -c "$run/sway.conf" >"$run/sway.log" 2>&1 &
sway_pid=$!
for _ in $(seq 50); do ls "$run"/wayland-* >/dev/null 2>&1 && break; sleep 0.1; done
export WAYLAND_DISPLAY="$(basename "$(ls "$run"/wayland-? | head -1)")"
mkdir -p "$run/gotg/stream"
sleep 600 & holder=$!
sed "s/\"pid\": 0/\"pid\": $holder/" /workspace/viz/stream.json >"$run/gotg/stream/stream.json"
cp /workspace/viz/stats.json "$run/gotg/stream/stats.json"
/workspace/viz/framewriter/target/debug/framewriter "$kind" | /workspace/GamesOnTheGo/rust/target/debug/gotg-killswitch --paint 2>"$run/paint.log" &
sleep 3
grim "$out"
kill %3 "$holder" "$sway_pid" 2>/dev/null || true
cat "$run/paint.log" >&2
