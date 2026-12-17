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
  # Without nvrtc GStreamer has no cudaconvertscale, and Wolf encodes on the CPU.
  if [[ -z "${GST_CUDA_NVRTC_LIBNAME:-}" && -e "$NVRTC_LIB" ]]; then
    export GST_CUDA_NVRTC_LIBNAME="$NVRTC_LIB"
    log "nvrtc for Wolf's NVENC pipelines: $NVRTC_LIB"
  fi
  # Beside Wolf, in its pid namespace: the uinput devices this container makes.
  "$self" nodes &
  exec "${WOLF_ENTRYPOINT:-/entrypoint.sh}"
}

# Run in the wolf container: Wolf's pads and danstick's clones are made through
# /dev/uinput by processes only this container's /proc shows, so no other
# pod's device can be published here (nodes.py).
nodes() { exec "$NODES_PYTHON" -I "$NODES_SCRIPT"; }

# Written once: Wolf adds paired clients to this file itself, and the app's
# run_cmd is a path on the PVC that never moves.
wolf_config() {
  local dir="$1" user="$2" cfg tmp
  cfg="$dir/cfg/config.toml"
  [[ -f "$cfg" ]] && return 0
  mkdir -p "$dir/cfg"
  tmp="$(mktemp "$dir/cfg/.config.XXXXXX")"
  {
    printf 'uuid = "%s"\n' "$(cat /proc/sys/kernel/random/uuid)"
    printf 'hostname = "GOTG %s"\nconfig_version = 7\npaired_clients = []\n\n' "$user"
    cat <<EOF
[[profiles]]
id = "moonlight-profile-id"

[[profiles.apps]]
title = "GOTG"
start_virtual_compositor = true
start_audio_server = true

[profiles.apps.runner]
type = "process"
run_cmd = "$(host_root)/bin/gotg-stream-host session"

EOF
    # The encoder pipelines, as upstream's default has them for this binary.
    sed -n '/^\[gstreamer\]$/,$p' "$WOLF_DEFAULTS" | grep -v '^)for_c++_include"$'
  } >"$tmp"
  mv "$tmp" "$cfg"
  log "wrote $cfg"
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
  mkdir -p "$dir"
  # A node kept from before a restart may name another pod's pad by now.
  find "$dir" -mindepth 1 -delete
  log "following $(wolf_socket) into $dir"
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
  local dir="$1" line event=""
  while IFS= read -r line; do
    line="${line%$'\r'}"
    case "$line" in
      "event: "*) event="${line#event: }" ;;
      "data: "*) input_event "$dir" "$event" "${line#data: }" ;;
    esac
  done
}

# A node's major:minor, from sysfs; waited for briefly, and never 0:0.
sysfs_numbers() {
  local name="$1" numbers i
  for ((i = 0; i < 20; i++)); do
    numbers="$(cat "${GOTG_STREAM_SYS:-/sys}/class/input/$name/dev" 2>/dev/null)" || numbers=""
    if [[ "$numbers" =~ ^[0-9]+:[0-9]+$ && "$numbers" != 0:0 ]]; then
      printf '%s' "$numbers"
      return 0
    fi
    sleep 0.1
  done
  return 1
}

input_event() {
  local dir="$1" event="$2" data="$3" action devname name numbers nodes=0 session
  case "$event" in
    *UnplugDeviceEvent) action=remove ;;
    *PlugDeviceEvent) action=add ;;
    *) return 0 ;;
  esac
  session="$(jq -r '.session_id // "?"' <<<"$data" 2>/dev/null || echo "?")"
  while IFS= read -r devname; do
    name="${devname#/dev/input/}"
    [[ "$name" =~ ^[A-Za-z0-9_.-]+$ ]] || continue
    nodes=$((nodes + 1))
    if [[ "$action" == remove ]]; then
      rm -f "${dir:?}/$name"
      log "session $session: remove $devname"
      continue
    fi
    # Wolf's event carries 0:0 here: the kernel's numbers are in sysfs.
    if ! numbers="$(sysfs_numbers "$name")"; then
      log "session $session: $devname has no device numbers in sysfs; not made"
      continue
    fi
    rm -f "${dir:?}/$name"
    # Overridable for the check alone: a build sandbox may not make devices.
    "${GOTG_STREAM_MKNOD:-mknod}" -m 666 "$dir/$name" c "${numbers%:*}" "${numbers#*:}"
    log "session $session: add $devname ($numbers)"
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
