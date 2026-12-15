# shellcheck shell=bash
# `gotg stream`: this machine as a Moonlight host, and the hosts this account
# can reach (docs/streaming-plan.md).

stream_usage() {
  cat <<'EOF'
usage: gotg stream <command>

  hosts [--json]              the hosts this account can stream from
  host [--backend wolf|sunshine] [--name <n>] [--address <a>] [--port <p>]
       [--gpu <g>] [--capacity <c>]
                              make this machine one: write the backend's GOTG app,
                              start it and the heartbeat as systemd --user units
  stop                        stop both units and take this host off the list
  beat [--loop]               post this host once (or every 60 s); what the unit runs
EOF
}

cmd_stream() {
  local sub="${1:-}"
  [[ $# -gt 0 ]] && shift || true
  case "$sub" in
    hosts | ls) stream_hosts "$@" ;;
    host) stream_host "$@" ;;
    stop) stream_stop "$@" ;;
    beat) stream_beat "$@" ;;
    help | -h | --help | "") stream_usage ;;
    *)
      printf 'error: unknown stream command: %s\n\n' "$sub" >&2
      stream_usage >&2
      exit 1
      ;;
  esac
}

stream_file() { printf '%s' "${GOTG_STREAM_FILE:-$GOTG_CONFIG_DIR/stream.json}"; }
stream_units_dir() { printf '%s' "${GOTG_SYSTEMD_USER_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}"; }
stream_systemctl() { "${GOTG_SYSTEMCTL:-systemctl}" --user "$@"; }
# The Spike card's `.#stream-session`: compositor, danstick and the picker as one launcher.
stream_session() { printf '%s' "${GOTG_STREAM_SESSION:-gotg-stream-session}"; }

stream_need_service() {
  service_have || die "no GOTG service is configured; run: gotg login"
}

stream_hosts() {
  local json=0
  case "${1:-}" in
    --json) json=1 ;;
    "") ;;
    *) die "usage: gotg stream hosts [--json]" ;;
  esac
  stream_need_service
  local out http
  out="$(mktemp)"
  http="$(service_curl -sS --max-time 30 -o "$out" -w '%{http_code}' "$(service_url)/stream/hosts")" || {
    rm -f "$out"
    die "could not reach the GOTG service at $(service_url)"
  }
  if [[ "$http" != 200 ]]; then
    rm -f "$out"
    die "the GOTG service answered HTTP $http listing stream hosts"
  fi
  if ((json)); then
    jq . "$out"
  elif [[ "$(jq '.hosts | length' "$out")" == 0 ]]; then
    log "no stream hosts; make this machine one with: gotg stream host"
  else
    jq -r --argjson now "$(date +%s)" '.hosts[] | [
        .name, .backend, "\(.address):\(.port)",
        (if .shared then "shared" else "yours" end),
        "\(.capacity) session\(if .capacity == 1 then "" else "s" end)",
        (if .gpu == "" then "-" else .gpu end),
        "seen \([$now - .last_seen, 0] | max)s ago"
      ] | @tsv' "$out" | printable_lines
  fi
  rm -f "$out"
}

# Server-chosen strings reach the terminal; keep tabs and newlines, drop escapes.
printable_lines() { tr -cd '[:print:]\t\n'; }

# This machine's address on its default route: what Moonlight on the same network reaches.
stream_default_address() {
  "${GOTG_IP:-ip}" -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | first_line
}

stream_default_gpu() {
  "${GOTG_LSPCI:-lspci}" 2>/dev/null | grep -E 'VGA|3D controller' | first_line |
    sed 's/^[^ ]* [^:]*: //' | cut -c1-64 || true
}

stream_default_name() {
  local name
  name="$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || true)"
  name="$(tr '[:upper:]' '[:lower:]' <<<"${name%%.*}" | tr -c 'a-z0-9_\n-' '-' | cut -c1-32)"
  printf '%s' "${name:-gotg}"
}

stream_host() {
  local backend=sunshine name="" address="" port=47989 gpu="" gpu_set=0 capacity=1
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --backend | --name | --address | --port | --gpu | --capacity)
        [[ $# -ge 2 ]] || die "$1 needs a value"
        case "$1" in
          --backend) backend="$2" ;;
          --name) name="$2" ;;
          --address) address="$2" ;;
          --port) port="$2" ;;
          --gpu) gpu="$2" gpu_set=1 ;;
          --capacity) capacity="$2" ;;
        esac
        shift 2
        ;;
      *) die "unknown option: $1 (see gotg stream help)" ;;
    esac
  done
  [[ "$backend" == wolf || "$backend" == sunshine ]] || die "--backend is wolf or sunshine, not $backend"
  [[ "$port" =~ ^[0-9]+$ ]] || die "--port is a number"
  [[ "$capacity" =~ ^[0-9]+$ ]] || die "--capacity is a number"
  stream_need_service
  [[ -n "$name" ]] || name="$(stream_default_name)"
  [[ -n "$address" ]] || address="$(stream_default_address)"
  [[ -n "$address" ]] || die "could not tell this machine's address; pass --address"
  ((gpu_set)) || gpu="$(stream_default_gpu)"

  mkdir -p "$GOTG_CONFIG_DIR"
  jq -n --arg name "$name" --arg backend "$backend" --arg address "$address" \
    --argjson port "$port" --arg gpu "$gpu" --argjson capacity "$capacity" \
    '{name: $name, backend: $backend, address: $address, port: $port, gpu: $gpu, capacity: $capacity}' \
    >"$(stream_file)"

  # One beat now, so a bad field is refused here and not in a unit's journal.
  stream_beat
  "stream_app_$backend"
  stream_write_units "$backend"
  stream_systemctl daemon-reload
  stream_systemctl enable --now gotg-stream-backend.service gotg-stream-heartbeat.service
  success "$name is streaming with $backend at $address:$port; pair it from Moonlight with the PIN this host shows"
}

# Sunshine's own app list, with GOTG's entry replaced and anybody else's kept.
stream_app_sunshine() {
  local apps="${GOTG_SUNSHINE_APPS:-${XDG_CONFIG_HOME:-$HOME/.config}/sunshine/apps.json}" tmp
  mkdir -p "$(dirname "$apps")"
  [[ -s "$apps" ]] || printf '{"env": {}, "apps": []}\n' >"$apps"
  tmp="$(mktemp "$apps.XXXXXX")"
  jq --arg cmd "$(stream_session)" \
    '.apps = ([.apps[]? | select(.name != "GOTG")] + [{name: "GOTG", cmd: $cmd, "auto-detach": "true"}])' \
    "$apps" >"$tmp" || {
    rm -f "$tmp"
    die "$apps is not JSON Sunshine wrote; fix or move it, then run this again"
  }
  mv "$tmp" "$apps"
}

# Wolf reads TOML; the GOTG app is added once, as a process runner.
stream_app_wolf() {
  local cfg="${GOTG_WOLF_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/wolf/config.toml}"
  mkdir -p "$(dirname "$cfg")"
  if [[ -f "$cfg" ]] && grep -q '^title = "GOTG"$' "$cfg"; then
    return 0
  fi
  cat >>"$cfg" <<EOF

[[apps]]
title = "GOTG"

[apps.runner]
type = "process"
run_cmd = "$(stream_session)"
EOF
}

stream_write_units() {
  local backend="$1" dir gotg bin
  dir="$(stream_units_dir)"
  mkdir -p "$dir"
  # The app root, not a store path: `gotg update` moves it, and a store path
  # the unit named would be collected from under it.
  gotg="$GOTG_APP_ROOT/bin/gotg"
  [[ -x "$gotg" ]] || gotg="$(readlink -f "${GOTG_BIN:-$GOTG_ROOT/bin/gotg}")"
  if [[ "$backend" == wolf ]]; then
    bin="${GOTG_WOLF:-wolf}"
  else
    bin="${GOTG_SUNSHINE:-sunshine}"
  fi
  bin="$(command -v "$bin" || printf '%s' "$bin")"
  cat >"$dir/gotg-stream-backend.service" <<EOF
[Unit]
Description=GOTG streaming backend ($backend)

[Service]
ExecStart=$bin
Restart=on-failure

[Install]
WantedBy=default.target
EOF
  cat >"$dir/gotg-stream-heartbeat.service" <<EOF
[Unit]
Description=GOTG stream host heartbeat
BindsTo=gotg-stream-backend.service
After=gotg-stream-backend.service

[Service]
Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR
ExecStart=$gotg stream beat --loop
Restart=always
RestartSec=10

[Install]
WantedBy=default.target
EOF
}

stream_beat() {
  local loop=0
  case "${1:-}" in
    --loop) loop=1 ;;
    "") ;;
    *) die "usage: gotg stream beat [--loop]" ;;
  esac
  [[ -f "$(stream_file)" ]] || die "this machine is not a stream host; run: gotg stream host"
  stream_need_service
  while :; do
    stream_post_once || ((loop)) || exit 1
    ((loop)) || return 0
    sleep "${GOTG_STREAM_HEARTBEAT:-60}"
  done
}

stream_post_once() {
  local out http
  out="$(mktemp)"
  http="$(service_curl -sS --max-time 20 -o "$out" -w '%{http_code}' -X POST \
    -H 'Content-Type: application/json' --data-binary @"$(stream_file)" \
    "$(service_url)/stream/hosts")" || {
    rm -f "$out"
    warn "could not reach the GOTG service at $(service_url)"
    return 1
  }
  if [[ "$http" != 200 ]]; then
    warn "the GOTG service refused this host (HTTP $http): $(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
    rm -f "$out"
    return 1
  fi
  rm -f "$out"
}

stream_stop() {
  [[ $# -eq 0 ]] || die "usage: gotg stream stop"
  stream_systemctl disable --now gotg-stream-heartbeat.service gotg-stream-backend.service || true
  [[ -f "$(stream_file)" ]] || return 0
  local name http
  name="$(jq -r .name "$(stream_file)")"
  stream_need_service
  http="$(service_curl -sS --max-time 20 -o /dev/null -w '%{http_code}' -X DELETE \
    "$(service_url)/stream/hosts/$name")" || die "could not reach the GOTG service at $(service_url)"
  case "$http" in
    200 | 404) log "$name is off the list" ;;
    *) die "the GOTG service answered HTTP $http removing $name" ;;
  esac
}
