# The launch's graphics card vendor, from DRM's PCI ids (embedded by Darner's and
# PengVIn's preLaunch, sourced by the client; gotg_ui/gpu.py reads it the same way).
# GOTG_GPU_VENDOR wins; GOTG_DRM_DIR points a test at a fake sysfs.

# nvidia | amd | intel | unknown. An NVIDIA card wins over a Ryzen or Intel
# iGPU beside it, and an AMD card over an Intel iGPU.
gotg_gpu_vendor() {
  if [ -n "${GOTG_GPU_VENDOR:-}" ]; then
    printf '%s\n' "$GOTG_GPU_VENDOR"
    return 0
  fi
  local drm="${GOTG_DRM_DIR:-/sys/class/drm}" f id seen=" "
  for f in "$drm"/card*/device/vendor; do
    [ -f "$f" ] || continue
    read -r id <"$f" || true
    seen+="$id "
  done
  case "$seen" in
    *" 0x10de "*) echo nvidia ;;
    *" 0x1002 "*) echo amd ;;
    *" 0x8086 "*) echo intel ;;
    *) echo unknown ;;
  esac
}
