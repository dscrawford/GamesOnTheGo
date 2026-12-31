# The launch's graphics card vendor, from DRM's PCI ids (embedded by Darner's
# preLaunch). GOTG_GPU_VENDOR wins; GOTG_DRM_DIR points a test at a fake sysfs.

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

# The most free video memory, in MiB, on any amdgpu card; nothing if none says.
gotg_gpu_amd_free_mb() {
  local drm="${GOTG_DRM_DIR:-/sys/class/drm}" dev id total used free best=""
  for dev in "$drm"/card*/device; do
    [ -f "$dev/vendor" ] && [ -f "$dev/mem_info_vram_total" ] && [ -f "$dev/mem_info_vram_used" ] || continue
    read -r id <"$dev/vendor" || true
    [ "$id" = 0x1002 ] || continue
    read -r total <"$dev/mem_info_vram_total" || true
    read -r used <"$dev/mem_info_vram_used" || true
    case "$total$used" in "" | *[!0-9]*) continue ;; esac
    free=$(((total - used) / 1048576))
    if [ -z "$best" ] || [ "$free" -gt "$best" ]; then best=$free; fi
  done
  [ -z "$best" ] || echo "$best"
}
