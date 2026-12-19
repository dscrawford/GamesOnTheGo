# Wolf, the runner behind a cluster host (nix/wolf.nix). Everything that knows
# Wolf's ports, config file, API socket and events is in this file.

# What the registry is told this host's backend is.
RUNNER=wolf

# A user's slot: Wolf's ports at their standard offsets from 47989 + 1000n,
# so slot 0 needs no port in Moonlight. The bridge's are reserved above.
WOLF_HTTP_BASE=47989
SLOT_WIDTH=1000
MAX_SLOT=17

slot_ports() {
  local slot="$1" b
  if ! [[ "$slot" =~ ^[0-9]+$ ]] || ((slot > MAX_SLOT)); then
    die "not a slot: $slot (0-$MAX_SLOT)"
  fi
  b=$((WOLF_HTTP_BASE + SLOT_WIDTH * slot))
  cat <<EOF
WOLF_HTTPS_PORT=$((b - 5))
WOLF_HTTP_PORT=$b
WOLF_CONTROL_PORT=$((b + 10))
WOLF_RTSP_SETUP_PORT=$((b + 21))
WOLF_VIDEO_PING_PORT=$((b + 111))
WOLF_AUDIO_PING_PORT=$((b + 211))
GOTG_BRIDGE_GATE_PORT=$((b + 300))
GOTG_BRIDGE_PORT=$((b + 301))
GOTG_BRIDGE_UDP_PORTS=$((b + 310))-$((b + 319))
EOF
}

export_slot_ports() {
  local line
  while IFS= read -r line; do
    export "${line?}"
  done < <(slot_ports "${GOTG_STREAM_SLOT:-0}")
}

stream_port() {
  export_slot_ports
  printf '%s' "$WOLF_HTTP_PORT"
}

# The Wolf container's command: its ports, then upstream's own entrypoint.
wolf_run() {
  export_slot_ports
  # hostNetwork shows Wolf every interface on the node; it reports this one.
  if [[ -n "${GOTG_STREAM_ADDRESS:-}" ]]; then
    export WOLF_INTERNAL_IP="$GOTG_STREAM_ADDRESS"
  fi
  # Zero copy hands each session Wolf's cached CUDA context, which this image's
  # gst-wayland-display (016b4fc) releases once too often: about every second
  # launch on node3 had no video (not-negotiated). wolf#501, gst-wayland-display#69.
  # Wolf's image sets it TRUE itself, so it is set here, not defaulted.
  export WOLF_USE_ZERO_COPY="${GOTG_WOLF_ZERO_COPY:-FALSE}"
  # Without nvrtc GStreamer has no cudaconvertscale, and Wolf encodes on the CPU.
  if [[ -z "${GST_CUDA_NVRTC_LIBNAME:-}" && -e "$NVRTC_LIB" ]]; then
    export GST_CUDA_NVRTC_LIBNAME="$NVRTC_LIB"
    log "nvrtc for Wolf's NVENC pipelines: $NVRTC_LIB"
  fi
  # The runtime puts node3's nodes into /dev/input at every start, and Wolf's
  # cont-init (ensure-groups) stats each one it globbed: they go before it
  # looks, not while. Then the loop, beside Wolf in its pid namespace.
  "$self" nodes --once
  "$self" nodes &
  # Before Wolf: its sessions inherit the GPU from this container.
  "$self" gpu || log "could not link the NVIDIA userspace; games get no GPU"
  # beat reads these from the shared runtime dir; a restarted pod streams nothing.
  rm -rf "$(shared_file busy)" "$(shared_file busy.d)" "$(shared_file clientless)"
  games_list || log "could not list this pod's games"
  # Wolf is upstream's Ubuntu image: with this script's tools first on PATH its
  # init could take nixpkgs' ldconfig, and on node3 (0366609) its EGL fell to mesa.
  PATH="${PATH#"$RUNTIME_PATH"}"
  PATH="${PATH#:}"
  exec "${WOLF_ENTRYPOINT:-/entrypoint.sh}"
}

# Run in the wolf container: Wolf's pads and danstick's clones are made through
# /dev/uinput by processes only this container's /proc shows, so no other
# pod's device can be published here (nodes.py).
nodes() { exec "$NODES_PYTHON" -I "$NODES_SCRIPT" "$@"; }

# Nix programs find a GPU in /run/opengl-driver. On node3 CDI mounts the node's
# own tree there, read-only, and it is used as it is; what it lacks, or a whole
# tree where there is none, goes in a dir of ours that game_run reads by env.
gpu() {
  local driver="${GOTG_OPENGL_DRIVER:-/run/opengl-driver}" own="${GOTG_GPU_DIR:-/run/gotg/gpu}" lib root icd
  local ld=()
  rm -rf "$own"
  mkdir -p "$own"
  : >"$own/env"
  GPU_FIXED="$own/driver"
  if gpu_usable "$driver"; then
    lib="$driver/lib"
    log "$driver: the node's NVIDIA userspace, used as mounted"
  else
    root="$(nvidia_root)" || {
      log "no NVIDIA userspace at $driver or mounted elsewhere; games get no GPU"
      return 0
    }
    driver="$own/opengl-driver"
    lib="$driver/lib"
    gpu_tree "$root" "$driver"
    log "$driver: the NVIDIA userspace at $root"
  fi
  gpu_deps "$lib"
  # The copies first, by name for glvnd's libGLX_nvidia; nothing else is there.
  if has_file "$GPU_FIXED" 'lib*'; then ld+=("$GPU_FIXED"); fi
  if [[ "$driver" == "$own/opengl-driver" ]]; then ld+=("$lib"); fi
  if ((${#ld[@]})); then gpu_env LD_LIBRARY_PATH "$(IFS=:; echo "${ld[*]}")"; fi
  icd="$(find "$driver/share/vulkan/icd.d" -name 'nvidia_icd*.json' 2>/dev/null | sort | head -1)" || icd=""
  if [[ -z "$icd" || -e "$GPU_FIXED/libGLX_nvidia.so.0" ]]; then
    icd="$own/nvidia_icd.json"
    icd_json "$(gpu_lib "$lib" libGLX_nvidia.so.0)" vulkan >"$icd"
  fi
  # NVIDIA's alone: node3's tree links mesa's ICDs and layers into a store
  # path the pod does not have.
  gpu_env VK_DRIVER_FILES "$icd"
  gpu_env VK_ICD_FILENAMES "$icd"
  gpu_env VK_LOADER_LAYERS_DISABLE '*MESA*'
  log "Vulkan ICD: $icd"
  gpu_env GOTG_AZAHAR_RENDERER vulkan
  gpu_gbm "$driver" "$own"
  gpu_drm
}

# A driver library by name: the copy gpu_deps made, else the tree's.
gpu_lib() {
  if [[ -e "$GPU_FIXED/$2" ]]; then printf '%s' "$GPU_FIXED/$2"; else printf '%s' "$1/$2"; fi
}

# The node's driver finds libX11, libdrm, ... by RUNPATH in node store paths CDI
# does not mount: on node3 libGLX_nvidia loaded in nothing that had not loaded
# them itself. A driver library that needs what nothing here resolves is copied
# with the image's (NVIDIA_DEPS) last on its RUNPATH: only the copies look
# there, so a process keeps the libraries it has, and Wolf sees none of it.
gpu_deps() {
  local lib="$1" so name real added missing copied=()
  local -A copy=()
  mkdir -p "$GPU_FIXED"
  for _ in 1 2 3; do
    added=0
    for so in "$lib"/lib*.so*; do
      name="${so##*/}"
      if [[ ! -f "$so" || -e "$GPU_FIXED/$name" ]] || ! gpu_unresolved "$so" >/dev/null; then continue; fi
      real="$(readlink -f "$so")"
      if [[ -n "${copy[$real]:-}" ]]; then
        ln -s "${copy[$real]}" "$GPU_FIXED/$name"
      else
        cp -L "$so" "$GPU_FIXED/$name"
        chmod u+w "$GPU_FIXED/$name"
        "$PATCHELF" --set-rpath "$GPU_FIXED:$(dirname "$real")$(gpu_rpath "$so"):$NVIDIA_DEPS/lib" "$GPU_FIXED/$name"
        copy[$real]="$name"
        copied+=("$name")
      fi
      added=1
    done
    if ((!added)); then break; fi
  done
  missing="$(gpu_unresolved_all "$lib")"
  log "driver libraries copied to take the image's: ${copied[*]:-none needed}; unresolved: ${missing:-nothing}"
}

# ":"-led RUNPATH of a library, or nothing.
gpu_rpath() {
  local rpath
  rpath="$("$PATCHELF" --print-rpath "$1" 2>/dev/null)" || rpath=""
  if [[ -n "$rpath" ]]; then printf ':%s' "$rpath"; fi
}

# The sonames a library (its copy, if made) needs that nothing here resolves;
# false when there are none.
gpu_unresolved() {
  local so="$1" out
  if [[ -e "$GPU_FIXED/${so##*/}" ]]; then so="$GPU_FIXED/${so##*/}"; fi
  out="$("$LDD" "$so" 2>/dev/null | sed -n 's/^[[:space:]]*\([^[:space:]]*\) => not found$/\1/p')" || out=""
  [[ -n "$out" ]] && printf '%s\n' "$out"
}

# Every soname still unresolved, each with the first library wanting it.
gpu_unresolved_all() {
  local so missing name
  for so in "$1"/lib*.so*; do
    if [[ -f "$so" ]]; then
      missing="$(gpu_unresolved "$so")" || continue
      while read -r name; do printf '%s (%s)\n' "$name" "${so##*/}"; done <<<"$missing"
    fi
  done | sort -u -k1,1 | paste -sd',' | sed 's/,/, /g'
}

# Xwayland's glamor, and so GLX for an X11 game (Azahar), is EGL on GBM. NVIDIA's
# EGL finds its platforms only in /etc or /usr/share, where NixOS links the tree's
# dir and the pod has none: copied here with absolute paths, plus what it lacks.
gpu_gbm() {
  local driver="$1" own="$2" lib="$1/lib" dir="$2/egl_external_platform.d" json so name vendor
  if [[ -e "$lib/gbm/nvidia-drm_gbm.so" ]]; then
    gpu_env GBM_BACKENDS_PATH "$lib/gbm"
  else
    mkdir -p "$own/gbm"
    ln -sfn "$lib/libnvidia-allocator.so.1" "$own/gbm/nvidia-drm_gbm.so"
    gpu_env GBM_BACKENDS_PATH "$own/gbm"
    log "GBM backend: $own/gbm"
  fi
  # NVIDIA's vendor files alone, as with Vulkan: mesa's dangle on node3.
  vendor="$(find "$driver/share/glvnd/egl_vendor.d" -name '*nvidia*.json' 2>/dev/null | sort | paste -sd:)" || vendor=""
  if [[ -e "$GPU_FIXED/libEGL_nvidia.so.0" ]]; then
    vendor="$own/10_nvidia.json"
    icd_json "$GPU_FIXED/libEGL_nvidia.so.0" >"$vendor"
  fi
  if [[ -n "$vendor" ]]; then
    gpu_env __EGL_VENDOR_LIBRARY_FILENAMES "$vendor"
  else
    gpu_env __EGL_VENDOR_LIBRARY_DIRS "$driver/share/glvnd/egl_vendor.d"
  fi
  gpu_env __GLX_VENDOR_LIBRARY_NAME nvidia
  mkdir -p "$dir"
  for json in "$driver"/share/egl/egl_external_platform.d/*.json; do
    [[ -e "$json" ]] || continue
    so="$(jq -r '.ICD.library_path // empty' "$json" 2>/dev/null)" || so=""
    [[ -n "$so" ]] || continue
    so="$(egl_platform_lib "$lib" "$so")" || continue
    icd_json "$so" >"$dir/${json##*/}"
  done
  for name in wayland gbm xcb xlib; do
    has_file "$dir" "*nvidia_$name*.json" && continue
    so="$(egl_platform_lib "$lib" "libnvidia-egl-$name.so.1")" || continue
    icd_json "$so" >"$dir/$(case $name in wayland) echo 10 ;; gbm) echo 15 ;; *) echo 20 ;; esac)_nvidia_$name.json"
  done
  gpu_env __EGL_EXTERNAL_PLATFORM_CONFIG_DIRS "$dir"
  log "EGL platforms: $(find "$dir" -name '*.json' -printf '%f\n' | sort | paste -sd' ')"
}

# A platform's library, by the path that exists here: as named, in the tree, or carried.
egl_platform_lib() {
  local lib="$1" so="$2"
  if [[ -e "${GPU_FIXED:-/nonexistent}/${so##*/}" ]]; then
    printf '%s' "$GPU_FIXED/${so##*/}"
  elif [[ "$so" == /* && -e "$so" ]]; then
    printf '%s' "$so"
  elif [[ -e "$lib/${so##*/}" ]]; then
    printf '%s' "$lib/${so##*/}"
  elif [[ -e "$EGL_PLATFORMS/lib/${so##*/}" ]]; then
    printf '%s' "$EGL_PLATFORMS/lib/${so##*/}"
  else
    log "EGL platform library $so is nowhere here"
    return 1
  fi
}

# GBM opens a DRM render node, which NVIDIA serves only with nvidia_drm's modeset on.
gpu_drm() {
  local nodes modeset
  nodes="$(find "${GOTG_STREAM_DEV:-/dev}/dri" -name 'renderD*' 2>/dev/null | sort | paste -sd' ')" || nodes=""
  modeset="$(cat "${GOTG_STREAM_SYS:-/sys}/module/nvidia_drm/parameters/modeset" 2>/dev/null)" || modeset="unset (nvidia_drm not loaded)"
  log "DRM: render nodes ${nodes:-none}; nvidia_drm modeset=$modeset"
  [[ -n "$nodes" && "$modeset" == Y ]] || log "GBM needs a render node and nvidia_drm modeset=Y: Xwayland will have no glamor, so no GLX"
}

gpu_usable() {
  [[ -e "$1/lib/libEGL_nvidia.so.0" && -e "$1/lib/libGLX_nvidia.so.0" ]] &&
    has_file "$1/share/glvnd/egl_vendor.d" "*nvidia*.json"
}

# The image's bash has no compgen.
has_file() { [[ -n "$(find "$1" -maxdepth 1 -name "$2" 2>/dev/null | head -1)" ]]; }

gpu_env() { printf '%s=%s\n' "$1" "$2" >>"${GOTG_GPU_DIR:-/run/gotg/gpu}/env"; }

# A tree of links to the driver CDI mounted (whole or file by file).
gpu_tree() {
  local root="$1" driver="$2" lib name
  mkdir -p "$driver/lib/gbm" "$driver/share/glvnd/egl_vendor.d"
  for lib in "$root"/lib/lib*.so*; do
    if [[ -e "$lib" ]]; then ln -sfn "$lib" "$driver/lib/${lib##*/}"; fi
  done
  # The platform glue is open source and not always in the driver's package.
  for name in libnvidia-egl-wayland.so.1 libnvidia-egl-gbm.so.1; do
    [[ -e "$driver/lib/$name" ]] || ln -sfn "$EGL_PLATFORMS/lib/$name" "$driver/lib/$name"
  done
  ln -sfn "$driver/lib/libnvidia-allocator.so.1" "$driver/lib/gbm/nvidia-drm_gbm.so"
  icd_json "$driver/lib/libEGL_nvidia.so.0" >"$driver/share/glvnd/egl_vendor.d/10_nvidia.json"
}

# The driver package's root: the store path CDI mounted libGLX_nvidia from.
nvidia_root() {
  local mounts="${GOTG_STREAM_MOUNTINFO:-/proc/self/mountinfo}" root
  root="$(awk '{print $5}' "$mounts" | grep -Eo '^(/[^/ ]+)*/[a-z0-9]{32}-nvidia-x11-[^/ ]+' |
    while IFS= read -r root; do if [[ -e "$root/lib/libGLX_nvidia.so.0" ]]; then echo "$root"; fi; done | sort -u)" || root=""
  [[ -n "$root" ]] || return 1
  (($(grep -c . <<<"$root") == 1)) || log "more than one NVIDIA userspace mounted; taking $(head -1 <<<"$root")"
  head -1 <<<"$root"
}

# Absolute paths, so no loader has to search for them.
icd_json() {
  if [[ "${2:-}" == vulkan ]]; then
    jq -n --arg lib "$1" '{file_format_version: "1.0.1", ICD: {library_path: $lib, api_version: "1.4"}}'
  else
    jq -n --arg lib "$1" '{file_format_version: "1.0.0", ICD: {library_path: $lib}}'
  fi
}

# Written once (Wolf adds paired clients itself); an older one gains "GOTG game"
# at its end, which TOML files under the last profile.
wolf_config() {
  local dir="$1" user="$2" cfg tmp
  cfg="$dir/cfg/config.toml"
  if [[ -f "$cfg" ]]; then
    if ! grep -Eq "^title = [\"']${GAME_APP}[\"']" "$cfg"; then
      { echo; wolf_app "$GAME_APP" game; } >>"$cfg"
      log "added \"$GAME_APP\" to $cfg"
    fi
    return 0
  fi
  mkdir -p "$dir/cfg"
  tmp="$(mktemp "$dir/cfg/.config.XXXXXX")"
  {
    printf 'uuid = "%s"\n' "$(cat /proc/sys/kernel/random/uuid)"
    printf 'hostname = "GOTG %s"\nconfig_version = 7\npaired_clients = []\n\n' "$user"
    printf '[[profiles]]\nid = "moonlight-profile-id"\n\n'
    wolf_app GOTG session
    echo
    wolf_app "$GAME_APP" game
    echo
    # The encoder pipelines, as upstream's default has them for this binary.
    sed -n '/^\[gstreamer\]$/,$p' "$WOLF_DEFAULTS" | grep -v '^)for_c++_include"$'
  } >"$tmp"
  mv "$tmp" "$cfg"
  log "wrote $cfg"
}

# The app Moonlight starts for one requested game (docs/streaming-per-game.md §2).
GAME_APP="GOTG game"

wolf_app() {
  printf '[[profiles.apps]]\ntitle = "%s"\nstart_virtual_compositor = true\nstart_audio_server = true\n\n' "$1"
  printf '[profiles.apps.runner]\ntype = "process"\nrun_cmd = "%s/bin/gotg-stream-host %s"\n' "$(host_root)" "$2"
}

wolf_socket() { printf '%s' "${WOLF_SOCKET_PATH:-${XDG_RUNTIME_DIR:-/run/user/wolf}/wolf.sock}"; }

wolf_api() {
  local method="$1" path="$2" body="${3:-}"
  curl -fsS --unix-socket "$(wolf_socket)" -X "$method" ${body:+-d "$body"} "http://localhost$path"
}

# The process runner passes an app no devices and pods share a kernel, so this
# pod's /dev/input is empty but for the pads its own Wolf announces.
inputs() {
  local dir="${GOTG_STREAM_INPUT_DIR:-/run/gotg/input}"
  log "following $(wolf_socket); $dir is the wolf container's nodes loop's (nodes.py)"
  while :; do
    if xbox_pads; then
      curl -sN --unix-socket "$(wolf_socket)" http://localhost/api/v1/events 2>/dev/null | input_events "$dir" || true
      log "Wolf's events ended; following again"
    fi
    sleep 1
  done
}

# A Deck's gyro makes Wolf a DualSense over uhid, which got no input nodes on
# node3 (no HID driver bound); an Xbox pad is uinput alone. One per slot.
XBOX_PADS='["XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX"]'

xbox_pads() {
  local listing id
  listing="$(wolf_api GET /api/v1/clients 2>/dev/null)" || return 1
  while IFS= read -r id; do
    [[ -n "$id" ]] || continue
    if wolf_api POST /api/v1/clients/settings "$(jq -nc --arg id "$id" --argjson pads "$XBOX_PADS" \
      '{client_id: $id, settings: {controllers_override: $pads}}')" >/dev/null; then
      log "client $id: Xbox pads"
    else
      log "client $id: could not set Xbox pads; Wolf picks its pad type"
    fi
  done < <(jq -r --argjson pads "$XBOX_PADS" \
    '.clients[] | select((.settings.controllers_override // []) != $pads) | .client_id // empty' <<<"$listing")
}

input_events() {
  local dir="$1" line event="" data sid away
  local -A ending=()
  # Sessions whose client left, for the beat (busy_now).
  away="$(shared_file clientless)"
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in
      "event: "*) event="${line#event: }" ;;
      "data: "*)
        data="${line#data: }"
        sid="$(session_of "$data")"
        case "$event" in
          *PauseStreamEvent)
            [[ -z "$sid" ]] || {
              mkdir -p "$away" && touch "$away/$sid"
              end_after "$sid" &
              ending[$sid]=$!
            }
            ;;
          *ResumeStreamEvent | *StopStreamEvent)
            [[ -z "$sid" ]] || rm -f "$away/$sid"
            if [[ -n "$sid" && -n "${ending[$sid]:-}" ]]; then
              kill "${ending[$sid]}" 2>/dev/null || true
              unset "ending[$sid]"
              [[ "$event" == *Stop* ]] || log "session $sid: its client came back"
            fi
            ;;
          *) input_event "$dir" "$event" "$data" ;;
        esac
        ;;
    esac
  done
}

# Wolf's ids are 64-bit; jq would round them.
session_of() { sed -n 's/.*"session_id": *"\{0,1\}\([0-9]\{1,20\}\).*/\1/p' <<<"$1"; }

# Wolf pauses a session whose client left and keeps it, its game and its
# danstick's clones, for good: like the personal host's --end-after (#62),
# nobody back within the grace ends it.
end_after() {
  local sid="$1" after="${GOTG_STREAM_END_AFTER:-30}"
  log "session $sid: its client left; ending it in ${after}s unless it comes back"
  sleep "$after"
  if wolf_api POST /api/v1/sessions/stop "{\"session_id\":\"$sid\"}" >/dev/null; then
    log "session $sid: ended, nobody came back"
  else
    log "session $sid: Wolf would not end it"
  fi
}

input_event() {
  local dir="$1" event="$2" data="$3" action devname name numbers nodes=0 session
  case "$event" in
    *UnplugDeviceEvent) action=remove ;;
    *PlugDeviceEvent) action=add ;;
    *) return 0 ;;
  esac
  session="$(jq -r '.session_id // "?"' <<<"$data" 2>/dev/null || echo "?")"
  # Said, not made: /dev/input has one writer, the loop beside Wolf, which
  # can prove a device is this pod's (nodes.py).
  while IFS= read -r devname; do
    name="${devname#/dev/input/}"
    [[ "$name" =~ ^[A-Za-z0-9_.-]+$ ]] || continue
    nodes=$((nodes + 1))
    numbers="$(cat "${GOTG_STREAM_SYS:-/sys}/class/input/$name/dev" 2>/dev/null)" || numbers="none in sysfs"
    log "session $session: Wolf says $action $devname ($numbers)"
  done < <(jq -r '.udev_events[]? | select((.DEVNAME // "") | startswith("/dev/input/")) | .DEVNAME' \
    <<<"$data" 2>/dev/null)
  # Wolf announces a pad whose nodes it never found too, with none in it.
  ((nodes > 0)) || log "session $session: $action named no /dev/input node (gotg-stream-host pads, in the wolf container)"
  log "$dir: $(find "$dir" -mindepth 1 -printf '%f ' | sed 's/ $//')"
}

# What a pad left in the kernel, for kubectl exec -c wolf: Wolf's uhid pads,
# whether each has input nodes, the modules they need, and /dev/input.
pads() {
  local entry mod
  for entry in /sys/devices/virtual/misc/uhid/*:*; do
    [[ -e "$entry" ]] || continue
    if [[ -d "$entry/input" ]]; then
      printf 'uhid %s: %s\n' "${entry##*/}" "$(find "$entry/input" -mindepth 1 -maxdepth 1 -printf '%f ')"
    else
      printf 'uhid %s: no input nodes (no HID driver bound)\n' "${entry##*/}"
    fi
  done
  for mod in uinput uhid hid_playstation; do
    if [[ -d "/sys/module/$mod" ]]; then printf 'module %s: loaded\n' "$mod"; else printf 'module %s: absent\n' "$mod"; fi
  done
  printf '/dev/input: %s\n' "$(find "${GOTG_STREAM_INPUT_DIR:-/dev/input}" -mindepth 1 -maxdepth 1 -printf '%f ')"
}

# Wolf's PIN prompt is a log line with a secret in it; the API socket is the
# way in that needs no log access, and only this pod has it.
pair() {
  local pin="${1:-}" pending count
  [[ "$pin" =~ ^[0-9]{4}$ ]] || die "usage: gotg-stream-host pair <the 4-digit PIN Moonlight shows>"
  pending="$(wolf_api GET /api/v1/pair/pending | jq -c '.requests[]')"
  count="$(grep -c . <<<"$pending" || true)"
  ((count > 0)) || die "no Moonlight is waiting to pair: start pairing in Moonlight first"
  ((count == 1)) || die "$count Moonlights are waiting to pair ($(jq -r .client_ip <<<"$pending" | paste -sd, -)); retry with one"
  wolf_api POST /api/v1/pair/client \
    "$(jq -c --arg pin "$pin" '{pair_secret, pin: $pin}' <<<"$pending")" >/dev/null
  log "paired $(jq -r .client_ip <<<"$pending")"
  xbox_pads || log "could not set Xbox pads yet; inputs sets them as it starts"
}

clients() { wolf_api GET /api/v1/clients | jq '.clients'; }
