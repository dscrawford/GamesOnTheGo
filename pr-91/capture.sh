#!/usr/bin/env bash
# capture.sh <repo> <rev> <out>: the real gpu step at <rev> on a node3-like read-only tree.
set -uo pipefail
repo=$1 rev=$2 out=$3
rm -rf "$out"; mkdir -p "$out"
t="$PWD/$out/ro"
mkdir -p "$t/lib/gbm" "$t/share/glvnd/egl_vendor.d" "$t/share/vulkan/icd.d" "$t/share/egl/egl_external_platform.d"
touch "$t/lib/libEGL_nvidia.so.0" "$t/lib/libGLX_nvidia.so.0" "$t/lib/libnvidia-egl-wayland.so.1" "$t/lib/gbm/nvidia-drm_gbm.so"
for f in glvnd/egl_vendor.d/10_nvidia.json glvnd/egl_vendor.d/50_mesa.json vulkan/icd.d/nvidia_icd.x86_64.json egl/egl_external_platform.d/10_nvidia_wayland.json; do echo '{}' >"$t/share/$f"; done
chmod -R a-w "$t"
{ printf '#!/usr/bin/env bash\nset -euo pipefail\nWOLF_DEFAULTS=x NVRTC_LIB=x NODES_PYTHON=x SESSION_MESA=x XPROP=x WLR_RANDR=x NODES_SCRIPT=x NOTICE_PYTHON=x NOTICE_SCRIPT=x EGL_PLATFORMS=/egl-platforms BRIDGE_BIN=x LIBRARY_TEMPLATE=x GOTG_REV=x\n'
  git -C "$repo" show "$rev:src/stream-host/wolf.sh"; git -C "$repo" show "$rev:src/stream-host/host.sh"; } >"$out/host"
chmod +x "$out/host"
{
  echo '$ gotg-stream-host gpu     # node3: /run/opengl-driver mounted read-only, no EGL GBM platform'
  GOTG_OPENGL_DRIVER="$t" GOTG_GPU_DIR="$PWD/$out/gpu" GOTG_STREAM_MOUNTINFO=/dev/null "$out/host" gpu 2>&1 | sed "s|$t|/run/opengl-driver|g; s|$PWD/$out/gpu|/run/gotg/gpu|g; s|^gotg-stream-host: ||"
  echo '$ cat /run/gotg/gpu/env    # what the game'"'"'s gamescope, and its Xwayland, get'
  sed "s|$t|/run/opengl-driver|g; s|$PWD/$out/gpu|/run/gotg/gpu|g" "$out/gpu/env"
} >"$out/capture.txt"
chmod -R u+w "$t"
