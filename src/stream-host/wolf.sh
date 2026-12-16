# Wolf, the runner behind a cluster host (nix/wolf.nix). Everything that knows
# Wolf's ports, config file, API socket and events is in this file.

# What the registry is told this host's backend is.
RUNNER=wolf

# A user's slot is a block of ports from GameStream's own 47989, so slot 0 is
# what Moonlight assumes and any other slot is `host:port` away. Each Wolf port
# keeps its standard offset from HTTP; the bridge's are reserved above them.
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
  exec "${WOLF_ENTRYPOINT:-/entrypoint.sh}"
}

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

# The process runner hands an app none of its client's devices, so this pod's
# /dev/input is an empty volume this fills from Wolf's own plug events: the
# pods share a kernel, and only these nodes are this user's pads.
inputs() {
  local dir="${GOTG_STREAM_INPUT_DIR:-/run/gotg/input}"
  mkdir -p "$dir"
  # A node kept from before a restart may name another pod's pad by now.
  find "$dir" -mindepth 1 -delete
  log "following $(wolf_socket) into $dir"
  while :; do
    curl -sN --unix-socket "$(wolf_socket)" http://localhost/api/v1/events 2>/dev/null | input_events "$dir" || true
    sleep 1
  done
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

input_event() {
  local dir="$1" event="$2" data="$3" action devname major minor name
  case "$event" in
    *UnplugDeviceEvent) action=remove ;;
    *PlugDeviceEvent) action=add ;;
    *) return 0 ;;
  esac
  while IFS=$'\t' read -r devname major minor; do
    name="${devname#/dev/input/}"
    [[ "$name" =~ ^[A-Za-z0-9_.-]+$ && "$major" =~ ^[0-9]+$ && "$minor" =~ ^[0-9]+$ ]] || continue
    rm -f "${dir:?}/$name"
    if [[ "$action" == add ]]; then
      # Overridable for the check alone: a build sandbox may not make devices.
      "${GOTG_STREAM_MKNOD:-mknod}" -m 666 "$dir/$name" c "$major" "$minor"
    fi
    log "$action $devname ($major:$minor)"
  done < <(jq -r '.udev_events[]? | select((.DEVNAME // "") | startswith("/dev/input/"))
                  | [.DEVNAME, (.MAJOR // ""), (.MINOR // "")] | @tsv' <<<"$data" 2>/dev/null)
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
}

clients() { wolf_api GET /api/v1/clients | jq '.clients'; }
