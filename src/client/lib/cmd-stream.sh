# shellcheck shell=bash
# `gotg stream`: this machine as a Moonlight host, and the hosts this account
# can reach (docs/streaming-plan.md, docs/stream-personal-host.md).

stream_usage() {
  cat <<'EOF'
usage: gotg stream <command>

  hosts [--json] [--game <platform>/<id> [--variant <v>]]
                              the hosts this account can stream from; with
                              --game, whether each can run it now (JSON v2),
                              its installed meaning that variant's build;
                              this machine's own host is marked "self"
  host [--backend sunshine|wolf] [--name <n>] [--address <a>[,<b>…]] [--port <p>]
       [--gpu <g>] [--capacity <c>] [--encoder nvidia|default]
       [--keep-awake|--no-keep-awake] [--end-after <seconds>|never]
       [--as <api file>|default]
                              make this machine one: build the backend from the
                              library, give it GOTG's app, and run it and the
                              heartbeat with the desktop session from now on,
                              and Sunshine's browser bridge, paired by itself;
                              a session nobody watches ends after --end-after
                              (default 30 s; 0 at once, never to keep it);
                              run again, it keeps every setting not given;
                              --as registers it as the user of another
                              credential (GOTG_API_FILE=<f> gotg login makes one);
                              --address 192.168.0.59,100.122.87.62 registers the
                              first and offers browsers all (LAN and tailnet);
                              without --address, browsers are offered the
                              default route's address and the tailnet's, if any
  pair <pin> [--client <name>]
                              pair the Moonlight client showing that PIN
  status                      backend, encoder, screen, paired clients, the app, the browser
                              bridge and whether the service reaches it, registry
  end                         end the running session: its game stopped and saves pushed
  stop                        undo `host`: units, GOTG's Sunshine, the registry entry
  beat [--loop]               post this host once (or every 60 s); what the unit runs
  run                         start GOTG's Sunshine on this session's display; what the unit runs
  request <host> <platform>/<id> [variant] [--version <v>] [--install] [--follow]
                              ask <host> for one game; then start "GOTG game"
                              on it from Moonlight within 60 s; --install has
                              <host> install it instead
  request --state <id>        one request's record, as JSON
  game                        what Sunshine runs as "GOTG game": the requested
                              game in gamescope on this host's own display
  picker                      what Sunshine runs as "GOTG": the picker, the same way
  inbox [--wait <s>]          pair the PINs and start the installs sent here, once
  prep [--game] | undo        what Sunshine runs as an app starts and ends

  client                      build GOTG's Moonlight from the library
  play <host> <platform>/<id> [variant] [--version <v>] [--resolution WxH] [--fps <n>]
                              stream one game from <host>: saves pushed, paired
                              through the service if need be, Moonlight until the
                              game ends, saves pulled. The last line is a sentence;
                              the status: 0 played, 3 service unreachable, 4 no
                              such host on, 5 host cannot run it, 6 busy or locked,
                              7 saves not pushed, 8 not paired, 9 refused, 10 never
                              started, 11 Moonlight failed, 12 saves not pulled,
                              13 none of the host's addresses answered (each is
                              tried in order; the first that answers is used)
EOF
}

cmd_stream() {
  local sub="${1:-}"
  [[ $# -gt 0 ]] && shift || true
  case "$sub" in
    hosts | ls) stream_hosts "$@" ;;
    host) stream_host "$@" ;;
    pair) stream_pair "$@" ;;
    status) stream_use_owner && stream_status "$@" ;;
    stop) stream_use_owner && stream_stop "$@" ;;
    end) stream_end "$@" ;;
    prep) stream_prep "$@" ;;
    undo) stream_undo "$@" ;;
    beat) stream_use_owner && stream_beat "$@" ;;
    run) stream_run "$@" ;;
    game) stream_game "$@" ;;
    picker) stream_picker "$@" ;;
    request) stream_request "$@" ;;
    client) stream_client "$@" ;;
    play) stream_play "$@" ;;
    inbox) stream_use_owner && stream_inbox "$@" ;;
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
# Whether a client watches, as `stream run`'s watcher last saw it.
stream_clients_file() { printf '%s' "$GOTG_STATE_DIR/stream-clients.json"; }
stream_units_dir() { printf '%s' "${GOTG_SYSTEMD_USER_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}"; }
stream_systemctl() { "${GOTG_SYSTEMCTL:-systemctl}" --user "$@"; }
# The launcher under the root, never a bare name: nothing puts it on PATH.
# Not GOTG_STREAM_SESSION: inside a streamed session that is its id.
stream_session() { printf '%s' "${GOTG_STREAM_SESSION_BIN:-$(stream_root)/bin/gotg-stream-session}"; }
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
  local json=0 game="" variant="" usage="usage: gotg stream hosts [--json] [--game <platform>/<id> [--variant <v>]]"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --json) json=1 ;;
      --game)
        [[ $# -ge 2 && "$2" == */* ]] || die "$usage"
        game="$2"
        shift
        ;;
      --variant)
        [[ $# -ge 2 && "$2" =~ ^[a-z0-9][a-z0-9_-]*$ ]] || die "$usage"
        variant="$2"
        shift
        ;;
      *) die "$usage" ;;
    esac
    shift
  done
  [[ -z "$variant" || -n "$game" ]] || die "$usage"
  variant="$(stream_variant_of "$game" "$variant")"
  [[ -z "$game" ]] || json=1
  stream_need_service
  local out http self=""
  out="$(mktemp)"
  if [[ -n "$game" ]]; then
    http="$(stream_fetch_hosts_for "$out" "$game" "$variant")"
    [[ "$http" == 200 ]] || {
      if [[ "$http" == 000 ]]; then
        warn "could not reach the GOTG service at $(service_url)"
      else
        warn "the GOTG service answered HTTP $http asking which hosts run $game"
      fi
      rm -f "$out"
      exit 1
    }
  else
    stream_fetch_hosts "$out" || {
      rm -f "$out"
      exit 1
    }
  fi
  # The picker on a host must not offer to stream from itself.
  [[ ! -f "$(stream_file)" ]] || self="$(jq -r '.name // empty' "$(stream_file)" 2>/dev/null || true)"
  if ((json)); then
    jq --arg self "$self" '.hosts |= map(. + {self: ($self != "" and .name == $self and (.shared | not))})' "$out"
  elif [[ "$(jq '.hosts | length' "$out")" == 0 ]]; then
    log "no stream hosts; make this machine one with: gotg stream host"
  else
    jq -r --argjson now "$(date +%s)" '.hosts[] | [
        .name, .backend, ((.addresses // [.address]) as $a | .port as $p |
          $a | map(if test(":") then "[\(.)]:\($p)" else "\(.):\($p)" end) | join(",")),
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

# The addresses the heartbeat registers (JSON): the --address list, else this
# host's and its tailnet's, so a client off the LAN still reaches it.
stream_offered_addresses() {
  local file
  file="$(stream_file)"
  jq -c --arg tailnet "$(stream_tailnet_address)" '
    if (.addresses // []) != [] then .addresses
    elif $tailnet == "" or $tailnet == .address then [.address]
    else [.address, $tailnet] end' "$file"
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
  grep -qiE '(VGA|3D controller).*nvidia' < <("${GOTG_LSPCI:-lspci}" 2>/dev/null)
}

# An AMD or Intel GPU, which the plain backend encodes on through VA-API, and
# no NVIDIA one: beside an iGPU, the screen may be the NVIDIA card's, which
# VA-API cannot encode, and a forced encoder has no fallback.
stream_has_vaapi_gpu() {
  local v vaapi=1
  for v in "${GOTG_SYS:-/sys}"/class/drm/card*/device/vendor; do
    [[ -f "$v" ]] || continue
    case "$(<"$v")" in
      0x10de) return 1 ;;
      0x1002 | 0x8086) vaapi=0 ;;
    esac
  done
  return "$vaapi"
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

stream_host() {
  local backend="" name="" address="" port="" gpu="" gpu_set=0 capacity=""
  local encoder="" keep_awake="" end_after="" as="" browser="" browser_set=0 browser_auto=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --keep-awake | --no-keep-awake)
        keep_awake=1
        [[ "$1" == --keep-awake ]] || keep_awake=0
        shift
        ;;
      --output)
        [[ $# -ge 2 ]] || die "$1 needs a value"
        warn "--output is gone: a sway host streams a headless output of its own, never a monitor"
        shift 2
        ;;
      --backend | --name | --address | --port | --gpu | --capacity | --encoder | --end-after | --as)
        [[ $# -ge 2 ]] || die "$1 needs a value"
        case "$1" in
          --backend) backend="$2" ;;
          --name) name="$2" ;;
          --address) address="$2" browser_set=1 ;;
          --port) port="$2" ;;
          --gpu) gpu="$2" gpu_set=1 ;;
          --capacity) capacity="$2" ;;
          --encoder) encoder="$2" ;;
          --end-after) end_after="$2" ;;
          --as) as="$2" ;;
        esac
        shift 2
        ;;
      *) die "unknown option: $1 (see gotg stream help)" ;;
    esac
  done
  # A re-run without a flag keeps what the last one set: a new name would be a
  # second host in the registry, and the old one's browser link would die.
  local was="{}" detected addresses=""
  # `--address <lan>,<tailnet>`: registered as is, so clients try each in order,
  # and the browser bridge offers them all (there is no STUN to find the tailnet one).
  if [[ "$address" == *,* ]]; then
    [[ "$address" =~ ^[0-9A-Fa-f.:]+(,[0-9A-Fa-f.:]+)+$ ]] || die "--address with a comma is a list of IP addresses, not $address"
    browser="$address" addresses="$address" address="${address%%,*}"
  fi
  [[ ! -f "$(stream_file)" ]] || was="$(jq -c . "$(stream_file)" 2>/dev/null || echo '{}')"
  ((browser_set)) || addresses="$(jq -r '.addresses // [] | join(",")' <<<"$was")"
  [[ -n "$backend" ]] || backend="$(jq -r '.backend // "sunshine"' <<<"$was")"
  [[ -n "$name" ]] || name="$(jq -r '.name // empty' <<<"$was")"
  [[ -n "$port" ]] || port="$(jq -r '.port // 47989' <<<"$was")"
  [[ -n "$capacity" ]] || capacity="$(jq -r '.capacity // 1' <<<"$was")"
  if ((!gpu_set)) && jq -e 'has("gpu")' >/dev/null <<<"$was"; then
    gpu="$(jq -r .gpu <<<"$was")" gpu_set=1
  fi
  if [[ -z "$address" ]]; then
    address="$(jq -r '.address // empty' <<<"$was")"
    detected="$(stream_default_address)"
    if [[ -z "$address" ]]; then
      address="$detected"
    elif [[ -n "$detected" && "$detected" != "$address" ]]; then
      log "keeping the address $address (this machine's default route is $detected; --address changes it)"
    fi
  fi
  if [[ -f "$(stream_local_file)" ]]; then
    [[ -n "$keep_awake" ]] || keep_awake="$(jq -r 'if .keep_awake then 1 else 0 end' "$(stream_local_file)")"
    [[ -n "$encoder" ]] || encoder="$(jq -r '.encoder // (if .encoder_note == "--encoder default" then "default" else "" end)' \
      "$(stream_local_file)")"
    if ((!browser_set)); then
      browser="$(jq -r '.browser_addresses // empty' "$(stream_local_file)")"
      browser_auto="$(jq -r '.browser_auto // empty' "$(stream_local_file)")"
    fi
  fi
  [[ -n "$keep_awake" ]] || keep_awake=0
  [[ "$backend" == wolf || "$backend" == sunshine ]] || die "--backend is wolf or sunshine, not $backend"
  [[ "$port" =~ ^[0-9]+$ ]] || die "--port is a number"
  [[ "$capacity" =~ ^[0-9]+$ ]] || die "--capacity is a number"
  [[ -z "$encoder" || "$encoder" == nvidia || "$encoder" == default ]] ||
    die "--encoder is nvidia or default, not $encoder"
  [[ -z "$end_after" || "$end_after" =~ ^([0-9]{1,6}|never)$ ]] || die "--end-after is seconds or never, not $end_after"
  stream_owner_setup "$as"
  stream_need_service
  [[ -n "$name" ]] || name="$(stream_default_name)"
  [[ -n "$address" ]] || address="$(stream_default_address)"
  [[ -n "$address" ]] || die "could not tell this machine's address; pass --address"
  if ((browser_set)); then
    browser_auto=false
  elif [[ "$browser_auto" == true || ("$browser_auto" != false && -z "$browser") ]]; then
    browser="$(stream_browser_auto "$address")" browser_auto=true
  else
    browser_auto=false
  fi
  ((gpu_set)) || gpu="$(stream_default_gpu)"

  mkdir -p "$GOTG_CONFIG_DIR"
  jq -n --arg name "$name" --arg backend "$backend" --arg address "$address" \
    --argjson port "$port" --arg gpu "$gpu" --argjson capacity "$capacity" --arg addresses "$addresses" \
    '{name: $name, backend: $backend, address: $address, port: $port, gpu: $gpu, capacity: $capacity}
      + if $addresses == "" then {} else {addresses: ($addresses | split(","))} end' \
    >"$(stream_file)"

  # One beat now, so a bad field or a missing grant is refused here and not
  # in a unit's journal.
  stream_beat
  local old_name
  old_name="$(jq -r '.name // empty' <<<"$was")"
  if [[ -n "$old_name" && ("$old_name" != "$name" || "$STREAM_OWNER_WAS" != "${GOTG_API_FILE:-}") ]]; then
    stream_unlist_as_before "$old_name" || warn "$old_name stays listed until its heartbeats stop being expected"
  fi
  local running="" active=0 conf_changed=0
  if [[ "$backend" == sunshine ]] && stream_systemctl is-active --quiet gotg-stream-backend.service 2>/dev/null; then
    active=1
    running="$(cat "$(stream_running_file)" 2>/dev/null || readlink "$(stream_root)" 2>/dev/null || true)"
  fi
  if [[ "$backend" == sunshine ]]; then
    stream_setup_sunshine "$encoder" "$keep_awake" "$end_after" "$browser" "$browser_auto"
    # Sunshine reads its conf once: a new screen left it on the old name,
    # which it no longer found, and it streamed monitor 0.
    ((active == 0)) || [[ ! -f "$(stream_running_file)" ]] ||
      [[ "$(cat "$(stream_running_settings)" 2>/dev/null)" == "$(stream_settings_hash)" ]] || conf_changed=1
  else
    stream_build_backend stream-backend
    stream_app_wolf
  fi
  stream_write_units "$backend" "$keep_awake"
  stream_owner_check_dropins
  stream_systemctl daemon-reload
  # Drops the target's .wants link an older client made for the heartbeat.
  stream_systemctl reenable gotg-stream-heartbeat.service
  stream_systemctl enable --now gotg-stream-backend.service gotg-stream-heartbeat.service
  stream_switch_backend "$running" "$conf_changed"
  stream_session_target_hint
  if [[ "$backend" == sunshine ]]; then
    stream_bridge_setup
  else
    log "browsers play a Wolf host through its own bridge (docs/stream-host.md); none is set up here"
  fi
  success "$name is streaming with $backend at $address:$port"
  log "clients try, in order: $(stream_offered_addresses | jq -r 'join(", ")')"
  if [[ "$backend" == sunshine ]]; then
    log "pair a client: choose $name in Moonlight, then run: gotg stream pair <the PIN it shows>"
    log "while a client is connected, this desktop's sound plays there, not here"
  fi
}

# `enable --now` leaves a running unit on the root and the conf it started with.
stream_switch_backend() {
  local running="$1" conf_changed="${2:-0}" now what
  now="$(readlink "$(stream_root)" 2>/dev/null || true)"
  if [[ -n "$running" && "$running" != "$now" ]]; then
    what="the new build (${now##*/})"
  elif ((conf_changed)); then
    what="its new settings"
  else
    return 0
  fi
  if [[ -n "$("$(stream_session)" --list 2>/dev/null)" ]]; then
    warn "a client is connected, so the backend keeps running without $what; it takes them at the next login"
    log "  to switch once the stream ends: systemctl --user restart gotg-stream-backend gotg-stream-heartbeat"
    return 0
  fi
  log "restarting the backend on $what"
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
  local encoder="$1" keep_awake="$2" end_after="$3" attr=stream-backend user password local_file note="" cost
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
  stream_build_backend "$attr"

  local_file="$(stream_local_file)"
  user="$( [[ -f "$local_file" ]] && jq -r '.user // empty' "$local_file" || true)"
  password="$( [[ -f "$local_file" ]] && jq -r '.password // empty' "$local_file" || true)"
  [[ -n "$user" ]] || user=gotg
  [[ -n "$end_after" ]] || end_after="$( [[ -f "$local_file" ]] && jq -r '.end_after // empty' "$local_file" || true)"
  [[ -n "$end_after" ]] || end_after=30
  local creds=0
  [[ -n "$password" && -f "$(stream_sunshine_dir)/credentials.json" ]] || creds=1
  [[ -n "$password" ]] || password="$(stream_new_password)"
  (umask 077 && jq -n --arg attr "$attr" --argjson keep_awake "$keep_awake" \
    --arg user "$user" --arg password "$password" --arg encoder "$1" \
    --arg note "$note" --arg end_after "$end_after" --arg browser "${4:-}" --arg auto "${5:-false}" \
    '{attr: $attr, keep_awake: ($keep_awake == 1), user: $user, password: $password,
      encoder: $encoder, encoder_note: $note, end_after: $end_after, browser_auto: ($auto == "true")}
      + if $browser == "" then {} else {browser_addresses: $browser} end' \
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

# What this client runs from the backend root: Sunshine, and gamescope and
# pactl for a streamed game. The names <root> lacks, on one line.
stream_root_lacks() {
  local root="$1" bin missing=()
  for bin in sunshine gamescope pactl; do
    [[ -x "$root/bin/$bin" ]] || missing+=("$bin")
  done
  printf '%s' "${missing[*]}"
}

stream_build_backend() {
  local attr="$1" library="${2:-}" root new lacks
  [[ -n "$library" ]] || library="$(stream_library)"
  root="$(stream_root)"
  log "building $attr from $library"
  # A root with all this client needs is not swapped for one without: the
  # library's gotg pin can be older than this command (an owner testing a branch).
  if [[ -L "$root" && -z "$(stream_root_lacks "$root")" ]]; then
    new="$root.new"
    stream_nix_backend "$library" "$attr" "$new"
    lacks="$(stream_root_lacks "$new")"
    rm -f "$new"
    if [[ -n "$lacks" ]]; then
      warn "$library builds a $attr without $lacks: its gotg is older than this command; kept the backend already at $root (bring the library up: gotg update)"
      return 0
    fi
  fi
  stream_nix_backend "$library" "$attr" "$root"
  lacks="$(stream_root_lacks "$root")"
  [[ -z "$lacks" ]] ||
    warn "$library builds a $attr without $lacks: its gotg is older than this command, and no game can be streamed from here until: gotg update"
}

# <library> <attr> <out link>
stream_nix_backend() {
  # A CUDA Sunshine that no cache has is a long compile on a desktop somebody uses.
  "$(nix_bin)" build "$1#$2" -o "$3" --max-jobs 2 --cores 4 >&2 || {
    [[ "$2" == stream-backend-nvidia ]] &&
      log "  the NVENC build comes from cache.nixos-cuda.org; trust that cache, or pass --encoder default"
    rm -f "$(stream_root).new"
    die "could not build $2 from $1"
  }
}

# `gotg update` moves this root with the others; nothing if this is no host.
stream_update_root() {
  local library="$1" attr
  [[ -L "$(stream_root)" && -f "$(stream_local_file)" ]] || return 0
  attr="$(stream_local attr)"
  [[ "$attr" == stream-backend || "$attr" == stream-backend-nvidia ]] || return 0
  (stream_build_backend "$attr" "$library") || return 1
  log "$attr: up to date (the running host picks it up at the next login)"
  stream_bridge_update_root "$library"
}

# Sunshine's capture for the desktop this runs in: wlr only on wlroots, kwin
# on a Plasma that makes GOTG its own output, and else the portal, since kms
# would need cap_sys_admin.
stream_capture() {
  [[ -n "${GOTG_STREAM_CAPTURE:-}" ]] && {
    printf '%s' "$GOTG_STREAM_CAPTURE"
    return
  }
  local desk="${XDG_CURRENT_DESKTOP:-}"
  desk="${desk,,}"
  if [[ "$desk" == *gamescope* ]]; then
    echo x11
  elif [[ "$desk" == *kde* && "$(stream_headless)" == "$(stream_kwin_output)" ]]; then
    echo kwin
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
  local capture="$1" dir root output name port gotg
  dir="$(stream_sunshine_dir)"
  root="$(stream_root)"
  output="$(stream_headless)"
  name="$(jq -r .name "$(stream_file)")"
  port="$(jq -r .port "$(stream_file)")"
  mkdir -p "$dir" "$(dirname "$(stream_log_file)")"
  chmod 700 "$(stream_conf_dir)" "$dir"
  {
    # The web UI is GOTG's to use (`pair`, `status`), from this machine only.
    printf 'sunshine_name = %s\nport = %s\ncapture = %s\norigin_web_ui_allowed = pc\n' "$name" "$port" "$capture"
    [[ -z "$output" ]] || printf 'output_name = %s\n' "$output"
    # Left to probe, Sunshine tries Vulkan first and keeps an hevc_vulkan that
    # streamed two green bands on the Deck; VA-API is what E4 passed with.
    [[ "$(stream_local attr 2>/dev/null)" == stream-backend-nvidia ]] || ! stream_has_vaapi_gpu ||
      printf 'encoder = vaapi\n'
    # Sunshine's keyboard and mouse are the desk's: a typed key reached
    # whatever had focus there. Pads only.
    printf 'keyboard = disabled\nmouse = disabled\n'
    # A sink's name, not its monitor's: Sunshine records the sink's monitor.
    ! stream_sink_have || printf 'audio_sink = %s\n' "$STREAM_SINK"
    printf 'file_apps = %s\nfile_state = %s\ncredentials_file = %s\n' \
      "$dir/apps.json" "$dir/state.json" "$dir/credentials.json"
    printf 'pkey = %s\ncert = %s\nlog_path = %s\n' \
      "$dir/credentials/key.pem" "$dir/credentials/cert.pem" "$(stream_log_file)"
  } >"$dir/sunshine.conf"
  gotg="$(stream_gotg)"
  local sink=""
  ! stream_sink_have || sink="$STREAM_SINK"
  jq -n --arg cmd "$gotg stream picker" \
    --arg prep "$gotg stream prep" --arg undo "$gotg stream undo" \
    --arg game "$STREAM_GAME_APP" --arg game_cmd "$gotg stream game" --arg game_prep "$gotg stream prep --game" \
    --arg exit_timeout "$STREAM_GAME_EXIT_TIMEOUT" --arg sink "$sink" \
    '{env: (if $sink == "" then {} else {PULSE_SINK: $sink} end), apps: [
      {name: "GOTG", cmd: $cmd, "auto-detach": "true", "wait-all": "true",
        "prep-cmd": [{do: $prep, undo: $undo, elevated: "false"}]},
      {name: $game, cmd: $game_cmd, "auto-detach": "false", "wait-all": "true", "exit-timeout": $exit_timeout,
        "prep-cmd": [{do: $game_prep, undo: $undo, elevated: "false"}]}]}' >"$dir/apps.json"
}

# What the backend unit runs: the session's display found, then Sunshine.
stream_run() {
  [[ $# -eq 0 ]] || die "usage: gotg stream run"
  stream_need_host
  stream_find_display
  stream_foreign_gl
  local capture
  # The screen first: whether Plasma gets kwin depends on it.
  stream_headless_make
  capture="$(stream_capture)"
  # A new backend on a new screen: the last refusal is not about it.
  rm -f "$(stream_refusal_file)"
  stream_sink_ensure || true
  stream_sink_save
  stream_sunshine_files "$capture"
  cp "$(stream_sunshine_dir)/sunshine.conf" "$(stream_running_conf)"
  stream_settings_hash >"$(stream_running_settings)"
  log "GOTG's Sunshine on ${WAYLAND_DISPLAY:-${DISPLAY:-}}, capture $capture, screen $(stream_headless | sed 's/^$/(none of its own)/')"
  export CONFIGURATION_DIRECTORY
  CONFIGURATION_DIRECTORY="$(stream_conf_dir)"
  readlink "$(stream_root)" >"$(stream_running_file)" 2>/dev/null || true
  # $$ is the pid Sunshine is about to have.
  stream_watch "$$" </dev/null &
  exec "$(stream_root)/bin/sunshine" "$(stream_sunshine_dir)/sunshine.conf"
}

# SteamOS: the GL, Vulkan and VA-API drivers the backend's root was built
# against, for Sunshine's encoder and every gamescope it starts.
stream_foreign_gl() {
  local root
  root="$(stream_root)"
  foreign_gl_from "$root/share/gotg/foreign-gl"
  [[ -f "$root/share/gotg/foreign-gl.sh" ]] || return 0
  # shellcheck source=/dev/null
  source "$root/share/gotg/foreign-gl.sh"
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

# The app root, not a store path: `gotg update` moves it, and a store path a
# unit or Sunshine's app named would be collected from under it.
stream_gotg() {
  local gotg="$GOTG_APP_ROOT/bin/gotg"
  [[ -x "$gotg" ]] || gotg="$(readlink -f "${GOTG_BIN:-$GOTG_ROOT/bin/gotg}")"
  printf '%s' "$gotg"
}

stream_write_units() {
  local backend="$1" keep_awake="${2:-0}" dir gotg exec_backend exec_beat target inhibit
  dir="$(stream_units_dir)"
  mkdir -p "$dir"
  gotg="$(stream_gotg)"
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
# A target orders itself after what it wants unless told otherwise: wanted by
# the target and after the backend, this was a cycle that dropped the host at login.
After=$target
PartOf=$target

[Service]
Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR
Environment=GOTG_STATE_DIR=$GOTG_STATE_DIR
$(stream_owner_env)
ExecStart=$exec_beat
Restart=always
RestartSec=10
RestartPreventExitStatus=$STREAM_REFUSED

[Install]
# BindsTo stops it with the backend; this starts it with the backend, at login and on a restart.
WantedBy=gotg-stream-backend.service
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
  stream_install_reap_cut
  while :; do
    rc=0
    stream_post_once || rc=$?
    if ((rc == 2 && loop)); then
      log "not retrying: the service will not list this host until that changes; then run: systemctl --user restart gotg-stream-heartbeat"
      exit "$STREAM_REFUSED"
    fi
    ((rc == 0 || loop)) || exit 1
    ((loop)) || return 0
    stream_beat_wait "${GOTG_STREAM_HEARTBEAT:-60}"
  done
}

# 0 listed, 1 not this time, 2 refused (403): not allowed to host at all.
stream_post_once() {
  local out http error shared games
  out="$(mktemp)"
  http="$(stream_owner_send POST /stream/hosts "$out" "$(stream_beat_body)")"
  error="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
  shared="$(jq -r 'select(.shared == true) | .name' "$out" 2>/dev/null)" || shared=""
  games="$(jq -r '.games // empty' "$out" 2>/dev/null)" || games=""
  rm -f "$out"
  [[ "$http" != 200 || "$games" != stale ]] || stream_put_games "$(jq -r .name "$(stream_file)")"
  stream_beat_record "$http" "$error"
  case "$http" in
    200)
      # A cluster host is listed among everybody's machines, never asked.
      [[ -z "$shared" ]] || machines_report "$shared" >/dev/null 2>&1 || true
      return 0
      ;;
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
  # A stream playing here: what Moonlight is sending its host.
  local pads=""
  [[ ! -d "$(stream_live_dir)" ]] || pads="$(stream_pads_said)"
  [[ -z "$pads" ]] || printf '%-10s %s\n' pads "$pads"
  if [[ ! -f "$(stream_file)" ]]; then
    [[ -z "$pads" ]] || return 0
    die "this machine is not a stream host; run: gotg stream host"
  fi
  local name backend address port state root running encoder note capture output clients registry uhid session
  name="$(jq -r .name "$(stream_file)")"
  backend="$(jq -r .backend "$(stream_file)")"
  address="$(jq -r .address "$(stream_file)")"
  port="$(jq -r .port "$(stream_file)")"
  state="$(stream_systemctl is-active gotg-stream-backend.service 2>/dev/null || true)"
  root="$(readlink "$(stream_root)" 2>/dev/null || true)"
  printf '%-10s %s (%s) at %s:%s\n' host "$name" "$backend" "$address" "$port"
  printf '%-10s %s (Moonlight clients try them in order)\n' addresses "$(stream_offered_addresses | jq -r 'join(", ")')"
  printf '%-10s %s\n' owner "$(stream_owner_line)"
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
    # What the running Sunshine captures, which a later `host` does not move.
    local conf
    conf="$(stream_live_conf)"
    capture="$(sed -n 's/^capture = //p' "$conf" 2>/dev/null || true)"
    output="$(sed -n 's/^output_name = //p' "$conf" 2>/dev/null | first_line || true)"
    [[ -n "$output" ]] || output="$(stream_headless)"
    printf '%-10s %s, capture %s\n' screen "${output:-none of its own}" "${capture:-?}"
    [[ ! -f "$(stream_refusal_file)" ]] ||
      printf '%-10s %s\n' refused "$(jq -r '.reason' "$(stream_refusal_file)" | printable_lines)"
    clients="-"
    if [[ "$state" == active ]]; then
      clients="$(stream_sunshine_api GET /api/clients/list 2>/dev/null |
        jq -r '[.named_certs[]? | .name] | if length == 0 then "none" else join(", ") end' 2>/dev/null || true)"
    fi
    printf '%-10s %s\n' paired "$(printable "${clients:-unknown (Sunshine did not answer)}")"
    if [[ -w "${GOTG_UHID:-/dev/uhid}" ]]; then uhid=writable; else uhid="not writable: pads arrive as Xbox pads (docs/stream-personal-host.md)"; fi
    printf '%-10s %s\n' uhid "$uhid"
    printf '%-10s %s\n' app "$(stream_session_line)"
    local said
    said="$(grep -E '^g[0-9a-f]{16}: (saves|the saves)' "$(stream_game_log)" 2>/dev/null | tail -n 1 || true)"
    [[ -z "$said" ]] || printf '%-10s %s (%s)\n' saves "$(printable "$said")" "$(stream_game_log)"
    stream_bridge_status "$name"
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
  stream_bridge_stop
  stream_systemctl disable --now "${STREAM_UNITS[@]}" || true
  # Drop-ins too: the hand-made host needed one to reach the graphical session.
  rm -rf "$(stream_units_dir)"/gotg-stream-{backend,heartbeat}.service{,.d}
  stream_systemctl daemon-reload || true
  stream_headless_unplug
  stream_sink_unload
  # GOTG's Sunshine only; a person's own ~/.config/sunshine is not ours.
  rm -rf "$(stream_conf_dir)"
  rm -f "$(stream_running_conf)" "$(stream_running_settings)" "$(stream_refusal_file)"
  rm -f "$(stream_local_file)" "$(stream_beat_state)" "$(stream_log_file)" "$(stream_owner_file)"
  [[ -L "$(stream_root)" ]] && rm -f "$(stream_root)"
  [[ -f "$(stream_file)" ]] || return 0
  stream_need_service
  stream_unlist "$(jq -r .name "$(stream_file)")" || exit 1
  rm -f "$(stream_file)"
}

# Takes <name> off the registry; says why not on stderr.
stream_unlist() {
  local name="$1" http
  http="$(service_curl -sS --max-time 20 -o /dev/null -w '%{http_code}' -X DELETE \
    "$(service_url)/stream/hosts/$name")" || {
    warn "could not reach the GOTG service at $(service_url)"
    return 1
  }
  case "$http" in
    200 | 404) log "$name is off the list" ;;
    *)
      warn "the GOTG service answered HTTP $http removing $name"
      return 1
      ;;
  esac
}

# Sunshine keeps the app for a resume and tells it nothing; only its log says
# a client went (docs/stream-personal-host.md, "Closing Moonlight").
# Its "active sessions: N" is logged only as one starts, so the count is ours.
stream_watch() {
  local sunshine="$1" line clients=0 since="" deadline="" after now rc idle=0 held lonely=0 looked=0 sink
  stream_clients_record 0 "" ""
  while kill -0 "$sunshine" 2>/dev/null; do
    rc=0
    IFS= read -r -t 1 line || rc=$?
    if ((rc == 0)); then
      case "$line" in
        *"CLIENT CONNECTED"*)
          clients=$((clients + 1)) since="" deadline="" lonely=0
          stream_clients_record "$clients" "" ""
          ;;
        *"App exited with code ["* | *"Process terminated"* | *"Executing Undo Cmd"*)
          # Sunshine drops every client with the app and logs no DISCONNECTED
          # for them: counted on, three such exits kept a crashed client's game alive.
          # Its undo runs once the app's session is over, sometimes with neither line (#576).
          clients=0 since="" deadline="" lonely=0
          stream_clients_record 0 "" ""
          ;;
        *"Setting default sink to: ["*)
          # Its own sink or audio_sink: either way the desk's sound would go
          # into the stream. Twice: the log line can come before the change.
          sink="${line##*Setting default sink to: [}"
          sink="${sink%%]*}"
          # The recording opens after the line too, so it is pinned after each restore.
          (
            stream_sink_restore && stream_capture_pin "$sink" && sleep 1 &&
              stream_sink_restore && stream_capture_pin "$sink"
          ) </dev/null &
          ;;
        *"CLIENT DISCONNECTED"* | *": Ping Timeout"*)
          ((clients == 0)) || clients=$((clients - 1))
          if ((clients == 0)); then
            since="$(date +%s)" deadline=""
            after="$(stream_end_after)"
            # A game nobody watches is not kept for a resume.
            [[ "$after" == never ]] || ((after <= STREAM_GAME_END_AFTER)) ||
              [[ -z "$(stream_live_sessions | jq -r '.game // empty' 2>/dev/null)" ]] ||
              after=$STREAM_GAME_END_AFTER
            # Nor a picker with no game in it: a resume would get a fresh one, and while
            # it runs Sunshine refuses the owner's next launch ("already running").
            idle=0 lonely=0
            ! stream_idle_picker || { after=0 idle=1; }
            [[ "$after" == never ]] || deadline=$((since + after))
            stream_clients_record 0 "$since" "$deadline"
          fi
          ;;
      esac
    elif ((rc <= 128)); then
      break
    fi
    now="$(date +%s)"
    # A launch whose client never connects ("Initial Ping Timeout") logs no
    # disconnect either: without this its app kept the host busy for good.
    if ((clients == 0)) && [[ -z "$since" ]] && ((now - looked >= STREAM_WATCH_LOOK)); then
      looked=$now
      after="$(stream_end_after)"
      if [[ "$after" != never && -n "$(stream_live_sessions)" ]]; then
        ((after >= STREAM_CONNECT_GRACE)) || after=$STREAM_CONNECT_GRACE
        since=$now deadline=$((now + after)) idle=0 lonely=1
        stream_clients_record 0 "$since" "$deadline"
      fi
    fi
    if [[ -n "$deadline" ]] && ((now >= deadline)) && held="$(stream_session_held)" && ((held > now)); then
      deadline=$((held < now + STREAM_HOLD_MAX ? held : now + STREAM_HOLD_MAX))
      log "the client is reconnecting: the session is kept $((deadline - now)) s more"
      stream_clients_record 0 "$since" "$deadline"
    fi
    if [[ -n "$deadline" ]] && ((now >= deadline)); then
      # end_at stays, now past: status says it is ending.
      stream_clients_record 0 "$since" "$deadline"
      deadline=""
      if [[ -n "$(stream_live_sessions)" ]]; then
        if ((lonely)); then
          log "no client connected in $after s: ending the session"
        elif ((idle)); then
          log "the client left: ending the session"
        else
          log "nobody has watched for $after s: ending the session"
        fi
        stream_end_session || warn "could not end the session; see: gotg stream status"
      fi
    fi
  done < <(tail -n 0 -F "$(stream_log_file)" 2>/dev/null)
}

# A client changing its stream settings reconnects; it asks the service to hold the game.
STREAM_HOLD_MAX=30
# How long a launch may wait for its first client, and how often that is looked at.
STREAM_CONNECT_GRACE="${GOTG_STREAM_CONNECT_GRACE:-60}"
STREAM_WATCH_LOOK="${GOTG_STREAM_WATCH_LOOK:-5}"

# When the live session's request is held until (epoch seconds), or fails.
stream_session_held() {
  local id record
  id="$(stream_live_sessions | jq -r '.request // empty' 2>/dev/null | first_line)"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || return 1
  # The service shows a request only to its user, the host's owner: `run` is not.
  record="$(stream_as_owner && service_curl -sS --max-time 5 "$(service_url)/stream/requests/$id" 2>/dev/null)" || return 1
  jq -er '.hold_until | numbers' <<<"$record" 2>/dev/null
}

stream_end_after() {
  local after
  after="$(stream_local end_after 2>/dev/null || true)"
  [[ "$after" =~ ^([0-9]+|never)$ ]] || after=30
  printf '%s' "$after"
}

stream_clients_record() {
  jq -n --argjson clients "$1" --arg since "$2" --arg end_at "$3" \
    '{clients: $clients, since: $since, end_at: $end_at}' >"$(stream_clients_file).tmp" 2>/dev/null &&
    mv "$(stream_clients_file).tmp" "$(stream_clients_file)"
}

stream_live_sessions() { "$(stream_session)" --list 2>/dev/null || true; }

# The live session is the "GOTG" picker, playing nothing.
stream_idle_picker() {
  local sessions id
  sessions="$(stream_live_sessions)"
  [[ -n "$sessions" && -z "$(jq -r '.game // empty' <<<"$sessions" 2>/dev/null)" ]] || return 1
  id="$(jq -r .id <<<"$sessions" | first_line)"
  [[ -z "$(stream_session_killswitch "$id")" ]]
}

# The kill switch watching a session's game: it stops the game the way the
# menu's Exit does. The one beside the picker (--overlay-only) is not a game's.
stream_session_killswitch() {
  local id="$1" p argv
  for p in "${GOTG_PROC:-/proc}"/[0-9]*; do
    [[ -O "$p" && -r "$p/cmdline" ]] || continue
    argv="$(tr '\0' ' ' 2>/dev/null <"$p/cmdline")" || continue
    [[ "${argv%% *}" == */gotg-killswitch || "${argv%% *}" == gotg-killswitch ]] || continue
    [[ "$argv" != *" --overlay-only "* ]] || continue
    # Not `tr | grep -q`: under pipefail, grep leaving early kills tr on a
    # large environ, and the session's own kill switch was skipped.
    grep -qxF "GOTG_STREAM_SESSION=$id" < <(tr '\0' '\n' 2>/dev/null <"$p/environ") || continue
    printf '%s\n' "${p##*/}"
  done
}

stream_wait_gone() {
  local pid="$1" tenths="$2"
  while ((tenths-- > 0)); do
    kill -0 "$pid" 2>/dev/null || return 0
    sleep 0.1
  done
  ! kill -0 "$pid" 2>/dev/null
}

# A game goes by its kill switch's Exit (saves pushed); the picker the way
# Moonlight's Quit takes it.
stream_end_session() {
  local sessions line id pid ks left=()
  sessions="$(stream_live_sessions)"
  [[ -n "$sessions" ]] || return 0
  while IFS= read -r line; do
    id="$(jq -r .id <<<"$line")"
    pid="$(jq -r .pid <<<"$line")"
    if [[ -n "$(jq -r '.game // empty' <<<"$line")" ]]; then
      # `stream game` stops it, pushes its saves and ends the request.
      log "$id: stopping the game"
      kill -TERM "$pid" 2>/dev/null || true
      stream_wait_gone "$pid" "$(((STREAM_GAME_EXIT_TIMEOUT - 5) * 10))" && continue
      warn "$id: still ending after $((STREAM_GAME_EXIT_TIMEOUT - 5)) s"
      left+=("$pid")
      continue
    fi
    ks="$(stream_session_killswitch "$id" | first_line)"
    if [[ -n "$ks" ]] && kill -USR1 "$ks" 2>/dev/null; then
      log "$id: stopping the game and pushing its saves"
      # The game's grace, then up to a minute for the push.
      stream_wait_gone "$ks" 900 || warn "$id: the kill switch is still at it after 90 s"
      stream_wait_gone "$pid" 50 && continue
    fi
    left+=("$pid")
  done <<<"$sessions"
  ((${#left[@]})) || return 0
  log "closing GOTG's app in Sunshine"
  stream_sunshine_api POST /api/apps/close >/dev/null 2>&1 || kill -TERM "${left[@]}" 2>/dev/null || true
  for pid in "${left[@]}"; do
    stream_wait_gone "$pid" 150 || {
      warn "session pid $pid is still running"
      return 1
    }
  done
}

stream_end() {
  [[ $# -eq 0 ]] || die "usage: gotg stream end"
  stream_need_host
  [[ -n "$(stream_live_sessions)" ]] || {
    log "no session is running"
    return 0
  }
  stream_end_session || die "the session did not end"
  success "the session has ended"
}

# Sunshine's Quit SIGTERMs only the picker's group; a game leads its own and its
# kill switch leaves on SIGTERM, so a slow or deaf game outlived its session.
# The saves and log watchers are left to finish. [id]: only that session's.
stream_end_leftovers() {
  local only="${1:-}" live p id argv pid tenths=$((${GOTG_STREAM_LEFTOVER_WAIT:-10} * 10)) pids=() left=()
  live="$(stream_live_sessions | jq -r .id 2>/dev/null || true)"
  for p in "${GOTG_PROC:-/proc}"/[0-9]*; do
    pid="${p##*/}"
    [[ "$pid" != "$$" && "$pid" != "$BASHPID" ]] || continue
    # Another user's environ is unreadable, and theirs is no session's.
    [[ -O "$p" ]] || continue
    kill -0 "$pid" 2>/dev/null || continue
    id="$(tr '\0' '\n' 2>/dev/null <"$p/environ" | sed -n 's/^GOTG_STREAM_SESSION=//p' | first_line)" || continue
    [[ -n "$id" && (-z "$only" || "$id" == "$only") ]] || continue
    ! grep -qxF "$id" <<<"$live" || continue
    argv="$(tr '\0' ' ' 2>/dev/null <"$p/cmdline")" || continue
    [[ "$argv" != *" saves watch "* && "$argv" != *" saves push "* && "$argv" != *" logs watch "* ]] || continue
    pids+=("$pid")
  done
  ((${#pids[@]})) || return 0
  log "the session has ended; stopping what it left running (pids ${pids[*]})"
  kill -TERM "${pids[@]}" 2>/dev/null || true
  while ((tenths-- > 0)); do
    left=()
    for pid in "${pids[@]}"; do
      ! kill -0 "$pid" 2>/dev/null || left+=("$pid")
    done
    ((${#left[@]})) || return 0
    sleep 0.1
  done
  warn "still running ${GOTG_STREAM_LEFTOVER_WAIT:-10} s after SIGTERM, killed: ${left[*]}"
  kill -KILL "${left[@]}" 2>/dev/null || true
}

# Sunshine runs these around its apps: the screen it captures made ready, or
# the session refused. Both apps place their gamescope by pid; focus never moves.
stream_prep() {
  local game=0
  case "${1:-}" in
    --game) game=1 ;;
    "") ;;
    *) die "usage: gotg stream prep [--game]" ;;
  esac
  stream_screen_ready
  stream_sink_save
  if ((game)); then
    stream_game_prepare
    rm -f "$(stream_refusal_file)"
    return 0
  fi
  rm -f "$(stream_refusal_file)"
}

stream_undo() {
  stream_end_leftovers
  "$(stream_session)" --sweep || true
  stream_headless_disable
  # Free now, not at the next beat: the owner's chooser said "busy" for a minute.
  (stream_use_owner && stream_post_once >/dev/null 2>&1 &)
}

# One line for `status`: the running session, and whether anybody watches it.
stream_session_line() {
  local sessions id what clients since end_at now
  sessions="$(stream_live_sessions)"
  [[ -n "$sessions" ]] || {
    echo none
    return
  }
  id="$(jq -r .id <<<"$sessions" | first_line)"
  what="$(jq -r '.game // empty' <<<"$sessions" | first_line)"
  if [[ -n "$what" ]]; then
    what="the game $(printable "$what")"
  elif [[ -n "$(stream_session_killswitch "$id")" ]]; then
    what="the picker, playing a game"
  else
    what="the picker"
  fi
  printf '%s, %s' "$id" "$what"
  [[ -f "$(stream_clients_file)" ]] || {
    echo
    return
  }
  clients="$(jq -r .clients "$(stream_clients_file)")"
  since="$(jq -r .since "$(stream_clients_file)")"
  end_at="$(jq -r .end_at "$(stream_clients_file)")"
  now="$(date +%s)"
  if ((clients > 0)); then
    echo ", a client watching"
  elif [[ -z "$since" ]]; then
    echo ", no client yet"
  elif [[ -n "$end_at" ]] && ((end_at <= now)); then
    echo ", no client for $((now - since))s; ending"
  elif [[ -n "$end_at" ]]; then
    echo ", no client for $((now - since))s; ends in $((end_at - now))s"
  else
    echo ", no client for $((now - since))s; kept (--end-after $(stream_end_after))"
  fi
}
