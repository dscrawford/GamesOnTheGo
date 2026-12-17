#!/usr/bin/env bash
# go.sh <out> [extra inside-cage line]: run.sh with this sandbox's paths.
set -u
cd /workspace/viz/wolfrun
read UI KS < bins; read WOLF_GL WOLF_EGL_VENDOR < glenv; export WOLF_GL WOLF_EGL_VENDOR
F="--inputs-from /workspace/GamesOnTheGo"
C=$(nix build $F --no-link --print-out-paths nixpkgs#gst_all_1.gstreamer.out 2>/dev/null)/lib/gstreamer-1.0
B=$(nix eval $F --raw nixpkgs#gst_all_1.gst-plugins-base.outPath 2>/dev/null)/lib/gstreamer-1.0
G=$(nix eval $F --raw nixpkgs#gst_all_1.gst-plugins-good.outPath 2>/dev/null)/lib/gstreamer-1.0
export GST_MORE="$C:$B:$G"
timeout 150 nix shell $F nixpkgs#gst_all_1.gstreamer nixpkgs#python3 nixpkgs#xprop nixpkgs#wlr-randr nixpkgs#grim /nix/store/9fr8j8k4g2bff241fsq8z17xhiwa5j97-cage-0.3.1 -c \
  ./run.sh /nix/store/zgx3mv4h9zbi1ygdl1n26ir4q0m3simh-gst-wayland-display-016b4fc/lib "$UI" "$KS/bin/gotg-killswitch" ${DSTICK:-/workspace/GamesOnTheGo/src/client/qa/danstick.py} "/workspace/viz/wolfrun/$1" "${2:-}" >/dev/null 2>&1
