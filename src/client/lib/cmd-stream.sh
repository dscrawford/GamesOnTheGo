# shellcheck shell=bash
# `gotg stream`: this machine as a Moonlight host, and the hosts this account
# can reach (docs/streaming-plan.md, docs/stream-personal-host.md).

stream_usage() {
  cat <<'EOF'
usage: gotg stream <command>

  hosts [--json]              the hosts this account can stream from
  host [--backend sunshine|wolf] [--name <n>] [--address <a>] [--port <p>]
       [--gpu <g>] [--capacity <c>] [--output <screen>] [--encoder nvidia|default]
       [--keep-awake]
                              make this machine one: build the backend from the
                              library, give it GOTG's app, and run it and the
                              heartbeat with the desktop session from now on
  pair <pin> [--client <name>]
                              pair the Moonlight client showing that PIN
  status                      backend, encoder, screen, paired clients, registry
  stop                        undo `host`: units, GOTG's Sunshine, the registry entry
  beat [--loop]               post this host once (or every 60 s); what the unit runs
  run                         start GOTG's Sunshine on this session's display; what the unit runs
EOF
}

cmd_stream() {
  local sub="${1:-}"
  [[ $# -gt 0 ]] && shift || true
  case "$sub" in
    hosts | ls) stream_hosts "$@" ;;
    host) stream_host "$@" ;;
    pair) stream_pair "$@" ;;
    status) stream_status "$@" ;;
    stop) stream_stop "$@" ;;
    beat) stream_beat "$@" ;;
    run) stream_run "$@" ;;
    help | -h | --help | "") stream_usage ;;
    *)
      printf 'error: unknown stream command: %s\n\n' "$sub" >&2
      stream_usage >&2
      exit 1
      ;;
  esac
}

# What the heartbeat posts, and nothing else: it goes to the service as is.
stream_file() { printf '%s' "${GOTG_STREAM_FILE:-$GOTG_CONFIG_DIR/stream.json}"; }
# This host's own settings and Sunshine's web credentials (0600).
stream_local_file() { printf '%s' "$GOTG_CONFIG_DIR/stream-host.json"; }
# Sunshine's whole state (CONFIGURATION_DIRECTORY/sunshine), never ~/.config/sunshine.
stream_conf_dir() { printf '%s' "$GOTG_CONFIG_DIR/stream"; }
stream_sunshine_dir() { printf '%s/sunshine' "$(stream_conf_dir)"; }
stream_root() { printf '%s' "${GOTG_STREAM_ROOT:-$GOTG_STATE_DIR/stream}"; }
stream_log_file() { printf '%s' "$GOTG_STATE_DIR/stream-sunshine.log"; }
stream_beat_state() { printf '%s' "$GOTG_STATE_DIR/stream-beat.json"; }
# The root the backend unit last started from; `host` compares it with the new one.
stream_running_file() { printf '%s' "$GOTG_STATE_DIR/stream-running-root"; }
stream_units_dir() { printf '%s' "${GOTG_SYSTEMD_USER_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}"; }
stream_systemctl() { "${GOTG_SYSTEMCTL:-systemctl}" --user "$@"; }
# The launcher under the root, never a bare name: nothing puts it on PATH.
stream_session() { printf '%s' "${GOTG_STREAM_SESSION:-$(stream_root)/bin/gotg-stream-session}"; }
# A host set up by hand before `host` could (2026-12-17); its pairing is adopted.
stream_adopt_dir() { printf '%s' "${GOTG_STREAM_ADOPT_DIR:-$GOTG_STATE_DIR/stream-host}"; }

# The heartbeat's exit when the service refuses the host outright: the unit
# does not restart on it, so a missing grant is one line in the journal.
STREAM_REFUSED=77
STREAM_UNITS=(gotg-stream-heartbeat.service gotg-stream-backend.service)

stream_need_service() {
  service_have || die "no GOTG service is configured; run: gotg login"
}

stream_need_host() {
  [[ -f "$(stream_local_file)" ]] || die "this machine is not a stream host; run: gotg stream host"
}

stream_local() { jq -r --arg k "$1" '.[$k] // empty' "$(stream_local_file)"; }

stream_hosts() {
  local json=0
  case "${1:-}" in
    --json) json=1 ;;
    "") ;;
    *) die "usage: gotg stream hosts [--json]" ;;
  esac
  stream_need_service
  local out
  out="$(mktemp)"
  stream_fetch_hosts "$out" || {
    rm -f "$out"
    exit 1
  }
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

# GET /stream/hosts into <file>; says why on stderr when it cannot.
stream_fetch_hosts() {
  local http
  http="$(service_curl -sS --max-time 30 -o "$1" -w '%{http_code}' "$(service_url)/stream/hosts")" || {
    warn "could not reach the GOTG service at $(service_url)"
    return 1
  }
  [[ "$http" == 200 ]] && return 0
  warn "the GOTG service answered HTTP $http listing stream hosts: $(printable "$(jq -r '.error // empty' "$1" 2>/dev/null)")"
  return 1
}

# Server-chosen strings reach the terminal; keep tabs and newlines, drop escapes.
printable_lines() { tr -cd '[:print:]\t\n'; }

# This machine's address on its default route: what Moonlight on the same network reaches.
stream_default_address() {
  "${GOTG_IP:-ip}" -4 route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p' | first_line
}

# lspci is neither shipped by GOTG nor on a NixOS desktop by default, so the
# kernel's own view comes after it.
stream_default_gpu() {
  local gpu
  gpu="$("${GOTG_LSPCI:-lspci}" 2>/dev/null | grep -E 'VGA|3D controller' | first_line |
    sed 's/^[^ ]* [^:]*: //' | cut -c1-64 || true)"
  [[ -n "$gpu" ]] || gpu="$(cat "${GOTG_PROC:-/proc}"/driver/nvidia/gpus/*/information 2>/dev/null |
    sed -n 's/^Model:[[:space:]]*//p' | first_line | cut -c1-64 || true)"
  printf '%s' "$gpu"
}

# NVIDIA's PCI vendor id on a DRM card. Asking only lspci, which this desktop
# lacks, gave an RTX 3080 Ti software encoding without a word.
stream_has_nvidia() {
  local v
  for v in "${GOTG_SYS:-/sys}"/class/drm/card*/device/vendor; do
    [[ -f "$v" && "$(<"$v")" == 0x10de ]] && return 0
  done
  "${GOTG_LSPCI:-lspci}" 2>/dev/null | grep -E 'VGA|3D controller' | grep -qi nvidia
}

# The cost of building the NVENC backend here, if no cache has its Sunshine;
# fails when one does, or when Nix cannot say.
stream_nvenc_cost() {
  local plan n size
  plan="$("$(nix_bin)" build "$1#stream-backend-nvidia" --dry-run 2>&1)" || return 1
  grep -qE '^ +/nix/store/[a-z0-9]+-sunshine-[^ ]*\.drv$' <<<"$plan" || return 1
  n="$(sed -n 's/^these \([0-9]*\) derivations will be built:$/\1/p' <<<"$plan")"
  size="$(sed -n 's/^these [0-9]* paths will be fetched (\([^,]*\) download.*/\1/p' <<<"$plan")"
  printf '%s derivations to build, %s to fetch' "${n:-1}" "${size:-nothing}"
}

stream_default_name() {
  local name
  name="$(hostname 2>/dev/null || cat /etc/hostname 2>/dev/null || true)"
  name="$(tr '[:upper:]' '[:lower:]' <<<"${name%%.*}" | tr -c 'a-z0-9_\n-' '-' | cut -c1-32)"
  printf '%s' "${name:-gotg}"
}

stream_swaymsg() { command -v "${GOTG_SWAYMSG:-swaymsg}" 2>/dev/null || true; }

# The output sway has focused now, so the host keeps serving the screen it
# was set up from rather than whichever has focus after the next login.
stream_focused_output() {
  local swaymsg
  swaymsg="$(stream_swaymsg)"
  [[ -n "$swaymsg" ]] || return 0
  "$swaymsg" -t get_outputs -r 2>/dev/null | jq -r '.[] | select(.focused) | .name' 2>/dev/null | first_line || true
}

stream_host() {
  local backend=sunshine name="" address="" port=47989 gpu="" gpu_set=0 capacity=1
  local output="" encoder="" keep_awake=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep-awake)
        keep_awake=1
        shift
        ;;
      --backend | --name | --address | --port | --gpu | --capacity | --output | --encoder)
        [[ $# -ge 2 ]] || die "$1 needs a value"
        case "$1" in
          --backend) backend="$2" ;;
          --name) name="$2" ;;
          --address) address="$2" ;;
          --port) port="$2" ;;
          --gpu) gpu="$2" gpu_set=1 ;;
          --capacity) capacity="$2" ;;
          --output) output="$2" ;;
          --encoder) encoder="$2" ;;
        esac
        shift 2
        ;;
      *) die "unknown option: $1 (see gotg stream help)" ;;
    esac
  done
  [[ "$backend" == wolf || "$backend" == sunshine ]] || die "--backend is wolf or sunshine, not $backend"
  [[ "$port" =~ ^[0-9]+$ ]] || die "--port is a number"
  [[ "$capacity" =~ ^[0-9]+$ ]] || die "--capacity is a number"
  [[ -z "$encoder" || "$encoder" == nvidia || "$encoder" == default ]] ||
    die "--encoder is nvidia or default, not $encoder"
  [[ -z "$output" || "$output" =~ ^[A-Za-z0-9_.-]{1,64}$ ]] || die "not a screen name: $output"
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

  # One beat now, so a bad field or a missing grant is refused here and not
  # in a unit's journal.
  stream_beat
  local running=""
  if [[ "$backend" == sunshine ]] && stream_systemctl is-active --quiet gotg-stream-backend.service 2>/dev/null; then
    running="$(cat "$(stream_running_file)" 2>/dev/null || readlink "$(stream_root)" 2>/dev/null || true)"
  fi
  if [[ "$backend" == sunshine ]]; then
    stream_setup_sunshine "$output" "$encoder" "$keep_awake"
  else
    stream_build_backend stream-backend
    stream_app_wolf
  fi
  stream_write_units "$backend" "$keep_awake"
  stream_systemctl daemon-reload
  stream_systemctl enable --now gotg-stream-backend.service gotg-stream-heartbeat.service
  stream_switch_backend "$running"
  stream_session_target_hint
  success "$name is streaming with $backend at $address:$port"
  if [[ "$backend" == sunshine ]]; then
    log "pair a client: choose $name in Moonlight, then run: gotg stream pair <the PIN it shows>"
    log "while a client is connected, this desktop's sound plays there, not here"
  fi
}

# `enable --now` leaves a running unit on the root it started from.
stream_switch_backend() {
  local running="$1" now
  now="$(readlink "$(stream_root)" 2>/dev/null || true)"
  [[ -n "$running" && "$running" != "$now" ]] || return 0
  if [[ -n "$("$(stream_session)" --list 2>/dev/null)" ]]; then
    warn "a client is connected, so the backend keeps running the old build; the new one starts at the next login"
    log "  to switch once the stream ends: systemctl --user restart gotg-stream-backend gotg-stream-heartbeat"
    return 0
  fi
  log "restarting the backend on the new build (${now##*/})"
  stream_systemctl restart gotg-stream-backend.service gotg-stream-heartbeat.service ||
    warn "could not restart it; run: systemctl --user restart gotg-stream-backend gotg-stream-heartbeat"
}

stream_session_target_hint() {
  stream_systemctl is-active --quiet graphical-session.target 2>/dev/null && return 0
  warn "graphical-session.target is not active, so the host will not come back by itself after a login"
  log "  on sway, end the config with (docs/stream-personal-host.md):"
  log "    exec systemctl --user import-environment WAYLAND_DISPLAY DISPLAY SWAYSOCK XDG_CURRENT_DESKTOP"
  log "    exec systemctl --user start sway-session.target"
}

stream_setup_sunshine() {
  local output="$1" encoder="$2" keep_awake="$3" attr=stream-backend user password local_file note="" cost
  case "$encoder" in
    "")
      if ! stream_has_nvidia; then
        note="no NVIDIA GPU found"
      elif cost="$(stream_nvenc_cost "$(stream_library)")"; then
        # Never a CUDA compile nobody asked for.
        note="NVIDIA GPU, but the NVENC build is in no cache this machine uses ($cost); docs/stream-personal-host.md, \"NVENC\""
        warn "encoding in software: $note"
      else
        encoder=nvidia
      fi
      ;;
    nvidia)
      cost="$(stream_nvenc_cost "$(stream_library)")" &&
        log "building the NVENC Sunshine here: $cost, then a CUDA compile under --max-jobs 2 --cores 4"
      ;;
    default) note="--encoder default" ;;
  esac
  [[ "$encoder" == nvidia ]] && attr=stream-backend-nvidia
  [[ -n "$output" ]] || output="$(stream_focused_output)"
  stream_build_backend "$attr"

  local_file="$(stream_local_file)"
  user="$( [[ -f "$local_file" ]] && jq -r '.user // empty' "$local_file" || true)"
  password="$( [[ -f "$local_file" ]] && jq -r '.password // empty' "$local_file" || true)"
  [[ -n "$user" ]] || user=gotg
  local creds=0
  [[ -n "$password" && -f "$(stream_sunshine_dir)/credentials.json" ]] || creds=1
  [[ -n "$password" ]] || password="$(stream_new_password)"
  (umask 077 && jq -n --arg attr "$attr" --arg output "$output" --argjson keep_awake "$keep_awake" \
    --arg user "$user" --arg password "$password" \
    --arg note "$note" \
    '{attr: $attr, output: $output, keep_awake: ($keep_awake == 1), user: $user, password: $password,
      encoder_note: $note}' \
    >"$local_file.tmp")
  mv "$local_file.tmp" "$local_file"

  stream_sunshine_files "$(stream_capture)"
  stream_adopt_pairing
  ((creds)) || return 0
  # Sunshine truncates its log_path when it starts, even for --creds: keep the
  # running backend's log out of it.
  local conf rc=0
  conf="$(stream_sunshine_dir)/creds.conf"
  sed "s|^log_path = .*|log_path = $GOTG_STATE_DIR/stream-sunshine-creds.log|" \
    "$(stream_sunshine_dir)/sunshine.conf" >"$conf"
  CONFIGURATION_DIRECTORY="$(stream_conf_dir)" \
    "$(stream_root)/bin/sunshine" "$conf" --creds "$user" "$password" >/dev/null || rc=$?
  rm -f "$conf"
  ((rc == 0)) || die "could not set GOTG's Sunshine credentials"
}

# Moonlight knows a host by the key and the uniqueid in its state; carrying
# them over keeps every client paired.
stream_adopt_pairing() {
  local old dir state pkey cert
  old="$(stream_adopt_dir)/sunshine.conf"
  dir="$(stream_sunshine_dir)"
  [[ -f "$old" && ! -e "$dir/state.json" ]] || return 0
  state="$(sed -n 's/^file_state *= *//p' "$old")"
  pkey="$(sed -n 's/^pkey *= *//p' "$old")"
  cert="$(sed -n 's/^cert *= *//p' "$old")"
  [[ -f "$state" && -f "$pkey" && -f "$cert" ]] || return 0
  mkdir -p "$dir/credentials"
  (umask 077 && cp "$state" "$dir/state.json" && cp "$pkey" "$dir/credentials/key.pem" &&
    cp "$cert" "$dir/credentials/cert.pem")
  log "kept the clients paired with $(stream_adopt_dir); it can be removed once this host works"
}

stream_new_password() {
  local pw
  pw="$(head -c 64 /dev/urandom | base64 | tr -dc 'A-Za-z0-9')"
  printf '%s' "${pw:0:32}"
}

stream_library() {
  local library
  library="$(gotg_library)"
  [[ -n "$library" ]] || die "no library configured: the stream backend is built from it (docs/nix-games.md)"
  printf '%s' "$library"
}

stream_build_backend() {
  local attr="$1" library
  library="$(stream_library)"
  log "building $attr from $library"
  # A CUDA Sunshine that no cache has is a long compile on a desktop somebody uses.
  "$(nix_bin)" build "$library#$attr" -o "$(stream_root)" --max-jobs 2 --cores 4 >&2 || {
    [[ "$attr" == stream-backend-nvidia ]] &&
      log "  the NVENC build comes from cache.nixos-cuda.org; trust that cache, or pass --encoder default"
    die "could not build $attr from $library"
  }
}

# `gotg update` moves this root with the others; nothing if this is no host.
stream_update_root() {
  local library="$1" attr
  [[ -L "$(stream_root)" && -f "$(stream_local_file)" ]] || return 0
  attr="$(stream_local attr)"
  [[ "$attr" == stream-backend || "$attr" == stream-backend-nvidia ]] || return 0
  "$(nix_bin)" build "$library#$attr" -o "$(stream_root)" --max-jobs 2 --cores 4 >&2 || return 1
  log "$attr: up to date (the running host picks it up at the next login)"
}

# Sunshine's capture for the desktop this runs in: wlr only on wlroots, and
# KWin and GNOME through the portal, since kms would need cap_sys_admin.
stream_capture() {
  [[ -n "${GOTG_STREAM_CAPTURE:-}" ]] && {
    printf '%s' "$GOTG_STREAM_CAPTURE"
    return
  }
  local desk="${XDG_CURRENT_DESKTOP:-}"
  desk="${desk,,}"
  if [[ "$desk" == *gamescope* ]]; then
    echo x11
  elif [[ "$desk" == *kde* ]]; then
    echo portal
  elif [[ -n "${SWAYSOCK:-}" || "$desk" == *sway* || "$desk" == *wlroots* ]]; then
    echo wlr
  elif [[ -n "${WAYLAND_DISPLAY:-}" ]]; then
    echo portal
  else
    echo x11
  fi
}

# GOTG's Sunshine: its conf and its one app, rewritten at every start so a
# moved root or a new screen needs nothing more than a restart.
stream_sunshine_files() {
  local capture="$1" dir root output name port focus="" swaymsg
  dir="$(stream_sunshine_dir)"
  root="$(stream_root)"
  output="$(stream_local output)"
  name="$(jq -r .name "$(stream_file)")"
  port="$(jq -r .port "$(stream_file)")"
  mkdir -p "$dir" "$(dirname "$(stream_log_file)")"
  chmod 700 "$(stream_conf_dir)" "$dir"
  {
    # The web UI is GOTG's to use (`pair`, `status`), from this machine only.
    printf 'sunshine_name = %s\nport = %s\ncapture = %s\norigin_web_ui_allowed = pc\n' "$name" "$port" "$capture"
    [[ -z "$output" ]] || printf 'output_name = %s\n' "$output"
    printf 'file_apps = %s\nfile_state = %s\ncredentials_file = %s\n' \
      "$dir/apps.json" "$dir/state.json" "$dir/credentials.json"
    printf 'pkey = %s\ncert = %s\nlog_path = %s\n' \
      "$dir/credentials/key.pem" "$dir/credentials/cert.pem" "$(stream_log_file)"
  } >"$dir/sunshine.conf"
  # sway opens the picker on the focused output: make it the captured one.
  swaymsg="$(stream_swaymsg)"
  if [[ "$capture" == wlr && -n "$output" && -n "$swaymsg" ]]; then
    focus="$swaymsg focus output $output"
  fi
  jq -n --arg cmd "$(stream_session) --backend sunshine" \
    --arg focus "$focus" --arg sweep "$(stream_session) --sweep" \
    '{env: {}, apps: [{name: "GOTG", cmd: $cmd, "auto-detach": "true", "wait-all": "true",
      "prep-cmd": [{do: $focus, undo: $sweep, elevated: "false"}]}]}' >"$dir/apps.json"
}

# What the backend unit runs: the session's display found, then Sunshine.
stream_run() {
  [[ $# -eq 0 ]] || die "usage: gotg stream run"
  stream_need_host
  stream_find_display
  local capture
  capture="$(stream_capture)"
  stream_sunshine_files "$capture"
  log "GOTG's Sunshine on ${WAYLAND_DISPLAY:-${DISPLAY:-}}, capture $capture, screen $(stream_local output | sed 's/^$/(the first)/')"
  export CONFIGURATION_DIRECTORY
  CONFIGURATION_DIRECTORY="$(stream_conf_dir)"
  readlink "$(stream_root)" >"$(stream_running_file)" 2>/dev/null || true
  exec "$(stream_root)/bin/sunshine" "$(stream_sunshine_dir)/sunshine.conf"
}

# A session that did not import its environment into systemd still has its
# sockets in the runtime dir.
stream_find_display() {
  local rt="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" s
  if [[ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]]; then
    for s in "$rt"/wayland-*; do
      [[ -S "$s" ]] || continue
      export WAYLAND_DISPLAY="${s##*/}"
      break
    done
  fi
  if [[ -z "${SWAYSOCK:-}" ]]; then
    for s in "$rt"/sway-ipc.*.sock; do
      [[ -S "$s" ]] || continue
      export SWAYSOCK="$s"
      break
    done
  fi
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "$rt/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$rt/bus"
  fi
  [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] || die "no display in this session to stream (no WAYLAND_DISPLAY, DISPLAY or $rt/wayland-*)"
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
  local backend="$1" keep_awake="${2:-0}" dir gotg exec_backend exec_beat target inhibit
  dir="$(stream_units_dir)"
  mkdir -p "$dir"
  # The app root, not a store path: `gotg update` moves it, and a store path
  # the unit named would be collected from under it.
  gotg="$GOTG_APP_ROOT/bin/gotg"
  [[ -x "$gotg" ]] || gotg="$(readlink -f "${GOTG_BIN:-$GOTG_ROOT/bin/gotg}")"
  exec_beat="$gotg stream beat --loop"
  if ((keep_awake)); then
    inhibit="$(command -v "${GOTG_SYSTEMD_INHIBIT:-systemd-inhibit}" || true)"
    [[ -n "$inhibit" ]] || die "--keep-awake needs systemd-inhibit, and there is none on PATH"
    exec_beat="$inhibit --what=sleep:idle --who=GOTG \"--why=a stream host is up\" $exec_beat"
  fi
  if [[ "$backend" == wolf ]]; then
    exec_backend="$(command -v "${GOTG_WOLF:-wolf}" || printf '%s' "${GOTG_WOLF:-wolf}")"
    target=default.target
  else
    # Sunshine mirrors the desktop: it lives and dies with the graphical session.
    exec_backend="$gotg stream run"
    target=graphical-session.target
  fi
  cat >"$dir/gotg-stream-backend.service" <<EOF
[Unit]
Description=GOTG streaming backend ($backend)
PartOf=$target
After=$target

[Service]
Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR
Environment=GOTG_STATE_DIR=$GOTG_STATE_DIR
ExecStart=$exec_backend
Restart=on-failure
RestartSec=5

[Install]
WantedBy=$target
EOF
  cat >"$dir/gotg-stream-heartbeat.service" <<EOF
[Unit]
Description=GOTG stream host heartbeat
BindsTo=gotg-stream-backend.service
After=gotg-stream-backend.service
PartOf=$target

[Service]
Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR
Environment=GOTG_STATE_DIR=$GOTG_STATE_DIR
ExecStart=$exec_beat
Restart=always
RestartSec=10
RestartPreventExitStatus=$STREAM_REFUSED

[Install]
WantedBy=$target
EOF
}

stream_beat() {
  local loop=0 rc
  case "${1:-}" in
    --loop) loop=1 ;;
    "") ;;
    *) die "usage: gotg stream beat [--loop]" ;;
  esac
  [[ -f "$(stream_file)" ]] || die "this machine is not a stream host; run: gotg stream host"
  stream_need_service
  while :; do
    rc=0
    stream_post_once || rc=$?
    if ((rc == 2 && loop)); then
      log "not retrying: the service will not list this host until that changes; then run: systemctl --user restart gotg-stream-heartbeat"
      exit "$STREAM_REFUSED"
    fi
    ((rc == 0 || loop)) || exit 1
    ((loop)) || return 0
    sleep "${GOTG_STREAM_HEARTBEAT:-60}"
  done
}

# 0 listed, 1 not this time, 2 refused (403): not allowed to host at all.
stream_post_once() {
  local out http error
  out="$(mktemp)"
  http="$(service_curl -sS --max-time 20 -o "$out" -w '%{http_code}' -X POST \
    -H 'Content-Type: application/json' --data-binary @"$(stream_file)" \
    "$(service_url)/stream/hosts")" || http=000
  error="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
  rm -f "$out"
  stream_beat_record "$http" "$error"
  case "$http" in
    200) return 0 ;;
    000)
      warn "could not reach the GOTG service at $(service_url)"
      return 1
      ;;
    403)
      warn "this account may not host streams (HTTP 403): ${error:-no stream grant}"
      return 2
      ;;
    *)
      warn "the GOTG service refused this host (HTTP $http): $error"
      return 1
      ;;
  esac
}

stream_beat_record() {
  mkdir -p "$(dirname "$(stream_beat_state)")"
  jq -n --argjson at "$(date +%s)" --arg http "$1" --arg error "$2" \
    '{at: $at, http: $http, error: $error}' >"$(stream_beat_state)" 2>/dev/null || true
}

# <method> <path> [<json body>] against GOTG's own Sunshine, over HTTPS pinned
# to the key it made, with the credentials `host` gave it.
stream_sunshine_api() {
  local method="$1" path="$2" body="${3:-}" cert pub port rc=0
  cert="$(stream_sunshine_dir)/credentials/cert.pem"
  [[ -f "$cert" ]] || {
    warn "GOTG's Sunshine has not started yet (no $cert); see: gotg stream status"
    return 1
  }
  port="$(($(jq -r .port "$(stream_file)") + 1))"
  pub="$(mktemp)"
  "${GOTG_OPENSSL:-$(stream_root)/bin/openssl}" x509 -in "$cert" -pubkey -noout >"$pub" || {
    rm -f "$pub"
    warn "could not read $cert"
    return 1
  }
  local args=(-sS --max-time 60 --insecure --pinnedpubkey "$pub" -X "$method")
  [[ -z "$body" ]] || args+=(-H 'Content-Type: application/json' --data-binary "$body")
  jq -r '"user = \"\(.user):\(.password)\""' "$(stream_local_file)" |
    "${GOTG_SUNSHINE_CURL:-curl}" --config - "${args[@]}" "https://127.0.0.1:$port$path" || rc=$?
  rm -f "$pub"
  return "$rc"
}

stream_pair() {
  local pin="" client=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --client)
        [[ $# -ge 2 ]] || die "--client needs a value"
        client="$2"
        shift 2
        ;;
      *)
        [[ -z "$pin" ]] || die "usage: gotg stream pair <pin> [--client <name>]"
        pin="$1"
        shift
        ;;
    esac
  done
  [[ "$pin" =~ ^[0-9]{4}$ ]] || die "usage: gotg stream pair <pin> [--client <name>]; the PIN is the four digits Moonlight shows"
  stream_need_host
  local pending n id name result
  pending="$(stream_sunshine_api GET /api/pin)" || die "could not ask GOTG's Sunshine who is waiting to pair"
  jq -e '.pairings | type == "array"' >/dev/null 2>&1 <<<"$pending" ||
    die "GOTG's Sunshine answered something that is not a list of pairings: $(printable "${pending:0:200}")"
  if [[ -n "$client" ]]; then
    pending="$(jq -c --arg c "$client" '{pairings: [.pairings[] | select(.name == $c)]}' <<<"$pending")"
  fi
  n="$(jq '.pairings | length' <<<"$pending")"
  if ((n == 0)); then
    die "no Moonlight client${client:+ named $client} is waiting to pair; choose this host in Moonlight first, then run this with the PIN it shows"
  elif ((n > 1)); then
    die "$n clients are waiting to pair: $(jq -r '[.pairings[].name] | join(", ")' <<<"$pending" | printable_lines); say which with --client <name>"
  fi
  id="$(jq -r '.pairings[0].id' <<<"$pending")"
  name="$(printable "$(jq -r '.pairings[0].name // "Moonlight"' <<<"$pending")")"
  [[ "$id" =~ ^[0-9a-fA-F]{32}$ ]] || die "GOTG's Sunshine gave a pairing id that is not one: $(printable "$id")"
  result="$(stream_sunshine_api POST /api/pin \
    "$(jq -nc --arg id "$id" --arg pin "$pin" --arg name "$name" '{pairing_id: $id, pin: $pin, name: $name}')")" ||
    die "could not send the PIN to GOTG's Sunshine"
  [[ "$(jq -r '.status // false' <<<"$result" 2>/dev/null)" == true ]] ||
    die "$name did not pair: a wrong PIN, or Moonlight stopped waiting; start again from Moonlight"
  success "$name is paired with this host"
}

stream_status() {
  [[ $# -eq 0 ]] || die "usage: gotg stream status"
  [[ -f "$(stream_file)" ]] || die "this machine is not a stream host; run: gotg stream host"
  local name backend address port state root running encoder note capture output clients registry uhid session
  name="$(jq -r .name "$(stream_file)")"
  backend="$(jq -r .backend "$(stream_file)")"
  address="$(jq -r .address "$(stream_file)")"
  port="$(jq -r .port "$(stream_file)")"
  state="$(stream_systemctl is-active gotg-stream-backend.service 2>/dev/null || true)"
  root="$(readlink "$(stream_root)" 2>/dev/null || true)"
  printf '%-10s %s (%s) at %s:%s\n' host "$name" "$backend" "$address" "$port"
  printf '%-10s %s%s\n' backend "${state:-unknown}" "${root:+, ${root##*/}}"
  running="$(cat "$(stream_running_file)" 2>/dev/null || true)"
  if [[ "$state" == active && -n "$running" && "$running" != "$root" ]]; then
    printf '%-10s %s\n' "" "running the older ${running##*/}; switch: systemctl --user restart gotg-stream-backend gotg-stream-heartbeat"
  fi
  session="$(stream_systemctl is-active graphical-session.target 2>/dev/null || true)"
  printf '%-10s graphical-session.target %s\n' session "${session:-unknown}"
  if [[ "$backend" == sunshine ]]; then
    encoder="$(grep -o 'Found H.264 encoder: .*' "$(stream_log_file)" 2>/dev/null | tail -n1 | sed 's/^Found H.264 encoder: //' || true)"
    note="$(stream_local encoder_note 2>/dev/null || true)"
    encoder="${encoder:-not known yet (Sunshine logs it when it starts)}"
    [[ -z "$note" || "$encoder" == *nvenc* ]] || encoder="$encoder; $note"
    printf '%-10s %s\n' encoder "$encoder"
    capture="$(sed -n 's/^capture = //p' "$(stream_sunshine_dir)/sunshine.conf" 2>/dev/null || true)"
    output="$(stream_local output 2>/dev/null || true)"
    printf '%-10s %s, capture %s\n' screen "${output:-the first}" "${capture:-?}"
    clients="-"
    if [[ "$state" == active ]]; then
      clients="$(stream_sunshine_api GET /api/clients/list 2>/dev/null |
        jq -r '[.named_certs[]? | .name] | if length == 0 then "none" else join(", ") end' 2>/dev/null || true)"
    fi
    printf '%-10s %s\n' paired "$(printable "${clients:-unknown (Sunshine did not answer)}")"
    if [[ -w "${GOTG_UHID:-/dev/uhid}" ]]; then uhid=writable; else uhid="not writable: pads arrive as Xbox pads (docs/stream-personal-host.md)"; fi
    printf '%-10s %s\n' uhid "$uhid"
  fi
  registry="$(stream_registry_line "$name")"
  printf '%-10s %s\n' registry "$registry"
}

stream_registry_line() {
  local name="$1" out last http error
  out="$(mktemp)"
  if service_have && stream_fetch_hosts "$out" 2>/dev/null; then
    last="$(jq -r --arg n "$name" '.hosts[] | select(.name == $n and (.shared | not)) | .last_seen' "$out" | first_line)"
    rm -f "$out"
    if [[ -n "$last" ]]; then
      printf 'listed, seen %ss ago\n' "$(($(date +%s) - last))"
      return
    fi
  fi
  rm -f "$out"
  [[ -f "$(stream_beat_state)" ]] || {
    echo "not listed"
    return
  }
  http="$(jq -r .http "$(stream_beat_state)")"
  error="$(jq -r .error "$(stream_beat_state)")"
  case "$http" in
    200) echo "not listed (the last beat was accepted)" ;;
    403) printable "not listed: refused (HTTP 403) ${error}" && echo ;;
    000) echo "not listed: the service was unreachable at the last beat" ;;
    *) printable "not listed: HTTP $http ${error}" && echo ;;
  esac
}

stream_stop() {
  [[ $# -eq 0 ]] || die "usage: gotg stream stop"
  stream_systemctl disable --now "${STREAM_UNITS[@]}" || true
  # Drop-ins too: the hand-made host needed one to reach the graphical session.
  rm -rf "$(stream_units_dir)"/gotg-stream-{backend,heartbeat}.service{,.d}
  stream_systemctl daemon-reload || true
  # GOTG's Sunshine only; a person's own ~/.config/sunshine is not ours.
  rm -rf "$(stream_conf_dir)"
  rm -f "$(stream_local_file)" "$(stream_beat_state)" "$(stream_log_file)"
  [[ -L "$(stream_root)" ]] && rm -f "$(stream_root)"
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
  rm -f "$(stream_file)"
}
