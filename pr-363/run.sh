#!/bin/sh
export XDG_RUNTIME_DIR=$(mktemp -d); chmod 700 $XDG_RUNTIME_DIR
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
sway -c /workspace/viz/sway/config > /workspace/viz/sway/sway.log 2>&1 &
SW=$!; sleep 2
export WAYLAND_DISPLAY=$(ls $XDG_RUNTIME_DIR | grep -m1 '^wayland-[0-9]$')
export SWAYSOCK=$(ls $XDG_RUNTIME_DIR/sway-ipc.* 2>/dev/null | head -1)
[ -n "$SWAYSOCK" ] || export SWAYSOCK=$(ls /run/user/*/sway-ipc.* $XDG_RUNTIME_DIR/../sway-ipc.* 2>/dev/null | head -1)
export LD_LIBRARY_PATH=/nix/store/x7d1v0lbqayqnikicyfcx049p8b8c3sk-libglvnd-1.7.0/lib:/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/lib __EGL_VENDOR_LIBRARY_DIRS=/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/share/glvnd/egl_vendor.d LIBGL_DRIVERS_PATH=/nix/store/x1yrdhwasbwp1m6f02m4s6hy3nj4znkl-mesa-26.3.2/lib/dri GALLIUM_DRIVER=llvmpipe
wtype -s 30000 a &
sleep 0.5
cd /workspace/GamesOnTheGo
GOTG_UI_FULLSCREEN=1 SDL_VIDEODRIVER=wayland timeout 40 /workspace/viz/py/bin/python /workspace/viz/sway/host.py src/ui 6 > /workspace/viz/sway/host.log 2>&1 </dev/null
echo rc=$? >> /workspace/viz/sway/host.log
kill $SW
