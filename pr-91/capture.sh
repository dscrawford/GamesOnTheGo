#!/usr/bin/env bash
# capture.sh <repo> <rev> <out>: the real gpu step at <rev> on a node3-like read-only tree.
set -uo pipefail
repo=$1 rev=$2 out=$3
rm -rf "$out"; mkdir -p "$out"
t="$PWD/$out/ro"
mkdir -p "$t/lib/gbm" "$t/share/glvnd/egl_vendor.d" "$t/share/vulkan/icd.d" "$t/share/egl/egl_external_platform.d"
touch "$t/lib/libnvidia-egl-gbm.so.1" "$t/lib/libEGL_nvidia.so.0" "$t/lib/libGLX_nvidia.so.0" "$t/lib/libnvidia-egl-wayland.so.1" "$t/lib/gbm/nvidia-drm_gbm.so"
for f in glvnd/egl_vendor.d/10_nvidia.json glvnd/egl_vendor.d/50_mesa.json vulkan/icd.d/nvidia_icd.x86_64.json egl/egl_external_platform.d/10_nvidia_wayland.json; do echo "{\"ICD\":{\"library_path\":\"libnvidia-egl-wayland.so.1\"}}" >"$t/share/$f"; done
mkdir -p "$PWD/$out/dev/dri" "$PWD/$out/sys/module/nvidia_drm/parameters"; touch "$PWD/$out/dev/dri/renderD128"; echo Y >"$PWD/$out/sys/module/nvidia_drm/parameters/modeset"
chmod -R a-w "$t"
{ printf '#!/usr/bin/env bash\nset -euo pipefail\nWOLF_DEFAULTS=x NVRTC_LIB=x NODES_PYTHON=x SESSION_MESA=x XPROP=x WLR_RANDR=x NODES_SCRIPT=x NOTICE_PYTHON=x NOTICE_SCRIPT=x EGL_PLATFORMS=/nix/store/wfn20jjn2i5p02nrpy1q32r31cmjc0ls-egl-x11-1.0.6 BRIDGE_BIN=x LIBRARY_TEMPLATE=x GOTG_REV=x\n'
  git -C "$repo" show "$rev:src/stream-host/wolf.sh"; git -C "$repo" show "$rev:src/stream-host/host.sh"; } >"$out/host"
chmod +x "$out/host"
{
  echo '$ gotg-stream-host gpu     # node3: read-only /run/opengl-driver, render node, modeset=Y'
  GOTG_OPENGL_DRIVER="$t" GOTG_GPU_DIR="$PWD/$out/gpu" GOTG_STREAM_DEV="$PWD/$out/dev" GOTG_STREAM_SYS="$PWD/$out/sys" GOTG_STREAM_MOUNTINFO=/dev/null "$out/host" gpu 2>&1 | sed "s|$t|/run/opengl-driver|g; s|$PWD/$out/gpu|/run/gotg/gpu|g; s|$PWD/$out/dev|/dev|g; s|/nix/store/wfn20jjn2i5p02nrpy1q32r31cmjc0ls-egl-x11-1.0.6|/nix/store/…-nvidia-egl-platforms|g; s|^gotg-stream-host: ||"
  echo '$ cat /run/gotg/gpu/env    # what the game'"'"'s gamescope, and its Xwayland, get'
  sed "s|$t|/run/opengl-driver|g; s|$PWD/$out/gpu|/run/gotg/gpu|g" "$out/gpu/env"
} >"$out/capture.txt"
chmod -R u+w "$t"
for j in "$out"/gpu/egl_external_platform.d/*.json; do
  [[ -e "$j" ]] || continue
  { echo "\$ jq -c . /run/gotg/gpu/egl_external_platform.d/${j##*/}"; jq -c . "$j" | sed "s|$t|/run/opengl-driver|g; s|/nix/store/wfn20jjn2i5p02nrpy1q32r31cmjc0ls-egl-x11-1.0.6|/nix/store/…-nvidia-egl-platforms|g"; } >>"$out/capture.txt"
done
