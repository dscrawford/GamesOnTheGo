# shellcheck shell=bash
# A Sunshine host's browser bridge (src/bridge): its root, its unit, its pairing
# with GOTG's Sunshine, and what `stream status` says of it.

# Where a bridge set up by hand (2026-12-18) already was; host adopts it.
stream_bridge_root() { printf '%s' "${GOTG_STREAM_BRIDGE_ROOT:-$GOTG_STATE_DIR/stream-bridge}"; }
stream_bridge_bin() { printf '%s/bin/gotg-stream-bridge' "$(stream_bridge_root)"; }
# The bridge's own pairing with Sunshine; it goes when GOTG's Sunshine does.
stream_bridge_state() { printf '%s' "$GOTG_STATE_DIR/bridge"; }
STREAM_BRIDGE_UNIT=gotg-stream-bridge.service
STREAM_BRIDGE_GATE=48100
STREAM_BRIDGE_UDP=48110-48119
# Sunshine lists the bridge's pairing under this name, not moonlight-web-stream's "roth".
STREAM_BRIDGE_CLIENT="GOTG browser"

stream_bridge_build() {
  local library err rc=0
  library="$(stream_library)"
  log "building gotg-stream-bridge from $library"
  err="$(mktemp)"
  "$(nix_bin)" build "$library#gotg-stream-bridge" -o "$(stream_bridge_root)" --max-jobs 2 --cores 4 2>"$err" || rc=$?
  if ((rc)) && grep -q "does not provide attribute.*gotg-stream-bridge" "$err"; then
    warn "this library's gotg is older than this command and has no gotg-stream-bridge; run: gotg update"
  elif ((rc)); then
    tail -n 20 "$err" >&2
  fi
  rm -f "$err"
  return "$rc"
}

# This machine's tailnet IPv4, if Tailscale is up here.
stream_tailnet_address() {
  local a
  a="$("${GOTG_TAILSCALE:-tailscale}" ip -4 2>/dev/null | first_line || true)"
  [[ -n "$a" ]] || a="$("${GOTG_IP:-ip}" -4 -o addr show dev tailscale0 2>/dev/null |
    sed -n 's/.* inet \([0-9.]*\)\/.*/\1/p' | first_line || true)"
  [[ "$a" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && printf '%s' "$a"
  return 0
}

# Left to pick, the bridge skipped tailscale0 and a tailnet browser found no pair
# (no STUN). Empty, so every interface, off the tailnet or for a kept address.
stream_browser_auto() {
  local address="$1" tailnet
  [[ "$address" == "$(stream_default_address)" ]] || return 0
  tailnet="$(stream_tailnet_address)"
  [[ -z "$tailnet" || "$tailnet" == "$address" ]] || printf '%s,%s' "$address" "$tailnet"
}

# `gotg update` moves the bridge's root with the backend's, and brings a list
# it picked itself up to date: a host set up before it existed gains the tailnet.
stream_bridge_update_root() {
  local library="$1"
  [[ -L "$(stream_bridge_root)" ]] || return 0
  "$(nix_bin)" build "$library#gotg-stream-bridge" -o "$(stream_bridge_root)" --max-jobs 2 --cores 4 >&2 || return 1
  log "gotg-stream-bridge: up to date (the running bridge picks it up at the next login)"
  stream_bridge_readdress
}

# After the bridge's root moved: a list it picked itself brought up to date.
stream_bridge_readdress() {
  local local_file was now
  local_file="$(stream_local_file)"
  was="$(jq -r '.browser_addresses // empty' "$local_file")"
  case "$(jq -r '.browser_auto // empty' "$local_file")" in
    false) return 0 ;;
    "") [[ -z "$was" ]] || return 0 ;;
  esac
  now="$(stream_browser_auto "$(jq -r '.address // empty' "$(stream_file)" 2>/dev/null)")"
  [[ "$now" != "$was" ]] || return 0
  (umask 077 && jq --arg b "$now" '.browser_auto = true | del(.browser_addresses)
    + if $b == "" then {} else {browser_addresses: $b} end' "$local_file" >"$local_file.tmp")
  mv "$local_file.tmp" "$local_file"
  stream_bridge_write_unit
  stream_systemctl daemon-reload
  if [[ -z "$(stream_live_sessions)" ]]; then
    stream_systemctl try-restart "$STREAM_BRIDGE_UNIT" || true
    log "gotg-stream-bridge: now offers browsers $(stream_bridge_offers)"
  else
    log "gotg-stream-bridge: offers browsers $(stream_bridge_offers) once the running stream ends and it restarts"
  fi
}

# `status`'s words for the addresses the bridge offers browsers.
stream_bridge_offers() {
  local addresses auto
  addresses="$(jq -r '.browser_addresses // empty' "$(stream_local_file)" 2>/dev/null || true)"
  auto="$(jq -r '.browser_auto // empty' "$(stream_local_file)" 2>/dev/null || true)"
  if [[ -z "$addresses" && "$auto" == true ]]; then
    printf "every interface it finds (no tailnet here; --address <lan>,<tailnet> names them)"
  elif [[ -z "$addresses" ]]; then
    printf "every interface it finds (--address <lan>,<tailnet> names them)"
  elif [[ "$auto" == true ]]; then
    printf '%s (the default route and the tailnet, picked by gotg)' "${addresses//,/, }"
  else
    printf '%s (as --address gave)' "${addresses//,/, }"
  fi
}

stream_bridge_write_unit() {
  local addresses
  addresses="$(jq -r '.browser_addresses // empty' "$(stream_local_file)" 2>/dev/null || true)"
  cat >"$(stream_units_dir)/$STREAM_BRIDGE_UNIT" <<EOF
[Unit]
Description=GOTG browser bridge: the gate the service relays browsers to
BindsTo=gotg-stream-backend.service
After=gotg-stream-backend.service
After=graphical-session.target
PartOf=graphical-session.target

[Service]
Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR
Environment=GOTG_BRIDGE_STATE=$(stream_bridge_state)
Environment=GOTG_STREAM_REFUSAL=$(stream_refusal_file)
$(stream_owner_env)
ExecStart=$(stream_bridge_bin) serve${addresses:+ --address $addresses}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=gotg-stream-backend.service
EOF
}

# What `host` does for the browser once the backend is up: the bridge built,
# its unit started, and paired. Moonlight works without it, so nothing here stops host.
stream_bridge_setup() {
  local unit was_root was_unit
  unit="$(stream_units_dir)/$STREAM_BRIDGE_UNIT"
  was_root="$(readlink "$(stream_bridge_root)" 2>/dev/null || true)"
  was_unit="$(cat "$unit" 2>/dev/null || true)"
  stream_bridge_build || {
    warn "browsers cannot play this host until gotg-stream-bridge builds; Moonlight still can"
    return 0
  }
  stream_bridge_write_unit
  stream_systemctl daemon-reload
  stream_systemctl enable --now "$STREAM_BRIDGE_UNIT"
  # A new build, or a hand-made unit replaced: picked up now unless a stream runs.
  if [[ "$was_root" != "$(readlink "$(stream_bridge_root)")" || "$was_unit" != "$(cat "$unit")" ]] &&
    [[ -z "$(stream_live_sessions)" ]]; then
    stream_systemctl try-restart "$STREAM_BRIDGE_UNIT" || true
  fi
  stream_bridge_pair || warn "the browser bridge is not paired; see: gotg stream status"
}

stream_bridge_stop() {
  stream_systemctl disable --now "$STREAM_BRIDGE_UNIT" 2>/dev/null || true
  rm -rf "$(stream_units_dir)/${STREAM_BRIDGE_UNIT:?}"{,.d} "$(stream_bridge_state)"
  [[ -L "$(stream_bridge_root)" ]] && rm -f "$(stream_bridge_root)"
  return 0
}

# `paired`'s exit: 0 paired, 1 not, 3 not running, 2 a bridge from before
# `paired` (argparse's usage error), waiting up to GOTG_STREAM_BRIDGE_WAIT
# seconds for a bridge that has just been started.
stream_bridge_paired_wait() {
  local tries="${GOTG_STREAM_BRIDGE_WAIT:-30}" rc
  while :; do
    rc=0
    "$(stream_bridge_bin)" paired >/dev/null 2>&1 || rc=$?
    ((rc == 3 && tries-- > 0)) || return "$rc"
    sleep 1
  done
}

# Pairs the bridge with GOTG's Sunshine, entering the PIN itself. A second run
# finds it paired and does nothing.
stream_bridge_pair() {
  local rc=0
  stream_bridge_paired_wait || rc=$?
  case "$rc" in
    0) return 0 ;;
    2)
      warn "the bridge here is older than this gotg, so it was not asked to pair; run gotg update, then gotg stream host"
      return 1
      ;;
    3)
      warn "the browser bridge did not start; see: journalctl --user -u $STREAM_BRIDGE_UNIT"
      return 1
      ;;
  esac
  stream_bridge_pair_once && return 0
  # A pair killed while it waited leaves Sunshine holding its session (409) and
  # failing every later PIN until Sunshine restarts.
  if ! stream_bridge_idle; then
    warn "pairing the browser bridge failed; Sunshine may hold a stale pairing, which only a restart clears"
    log "  a client is connected, so it was left alone; run gotg stream host again once the stream ends"
    return 1
  fi
  log "pairing the browser bridge failed; restarting GOTG's Sunshine (nobody is connected) and trying once more"
  stream_systemctl restart gotg-stream-backend.service "$STREAM_BRIDGE_UNIT" gotg-stream-heartbeat.service || return 1
  stream_bridge_paired_wait || rc=$?
  ((rc != 0)) || return 0
  ((rc == 1)) && stream_bridge_pair_once
}

# Nobody watching and no session: a Sunshine restart costs no one anything.
stream_bridge_idle() {
  local clients
  clients="$(jq -r '.clients // 0' "$(stream_clients_file)" 2>/dev/null || echo 0)"
  [[ "$clients" == 0 && -z "$(stream_live_sessions)" ]]
}

stream_bridge_pending_ids() {
  stream_sunshine_api GET /api/pin 2>/dev/null | jq -r '.pairings[]?.id' 2>/dev/null || true
}

# One attempt: the bridge asks Sunshine to pair and says its PIN on a JSON line;
# that PIN goes to the one pairing that was not waiting before.
stream_bridge_pair_once() {
  local out pid before line pin id="" tries rc=0 result port
  port="$(jq -r .port "$(stream_file)")"
  before="$(stream_bridge_pending_ids)"
  out="$(mktemp)"
  "$(stream_bridge_bin)" pair --json --host-port "$port" >"$out" 2>/dev/null &
  pid=$!
  tries=$((${GOTG_STREAM_BRIDGE_WAIT:-30} * 5))
  while [[ ! -s "$out" ]] && kill -0 "$pid" 2>/dev/null && ((tries-- > 0)); do sleep 0.2; done
  line="$(first_line <"$out")"
  pin="$(jq -r '.pin // empty' <<<"$line" 2>/dev/null || true)"
  if [[ -z "$pin" ]]; then
    kill "$pid" 2>/dev/null || true
    wait "$pid" 2>/dev/null || true
    rm -f "$out"
    [[ "$(jq -r '.paired // false' <<<"$line" 2>/dev/null)" != true ]] || return 0
    warn "the browser bridge did not start pairing: $(printable "$(jq -r '.error // empty' <<<"$line" 2>/dev/null || true)")"
    return 1
  fi
  tries=$((${GOTG_STREAM_BRIDGE_WAIT:-30} * 2))
  while [[ -z "$id" ]] && ((tries-- > 0)); do
    id="$(stream_bridge_pending_ids | grep -vxF -e "${before:-}" | grep -E '^[0-9a-fA-F]{32}$' | first_line || true)"
    [[ -n "$id" ]] || sleep 0.5
  done
  if [[ -n "$id" ]]; then
    result="$(stream_sunshine_api POST /api/pin \
      "$(jq -nc --arg id "$id" --arg pin "$pin" --arg name "$STREAM_BRIDGE_CLIENT" \
        '{pairing_id: $id, pin: $pin, name: $name}')" 2>/dev/null || true)"
    [[ "$(jq -r '.status // false' <<<"$result" 2>/dev/null)" == true ]] || rc=1
  else
    rc=1
  fi
  # Never left waiting with no PIN coming: that is the stale session.
  ((rc == 0)) || kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || rc=1
  line="$(tail -n 1 "$out")"
  rm -f "$out"
  [[ "$rc" == 0 && "$(jq -r '.paired // false' <<<"$line" 2>/dev/null)" == true ]] || return 1
  success "the browser bridge is paired with GOTG's Sunshine"
}

# `status`'s rows for the bridge: its unit, its pairing, and whether the service reaches it.
stream_bridge_status() {
  local name="$1" state root paired rc=0
  state="$(stream_systemctl is-active "$STREAM_BRIDGE_UNIT" 2>/dev/null || true)"
  root="$(readlink "$(stream_bridge_root)" 2>/dev/null || true)"
  if [[ -z "$root" ]]; then
    printf '%-10s %s\n' bridge "not set up: browsers cannot play this host; run: gotg stream host"
    return 0
  fi
  printf '%-10s %s, %s\n' bridge "${state:-unknown}" "${root##*/}"
  "$(stream_bridge_bin)" paired >/dev/null 2>&1 || rc=$?
  case "$rc" in
    0) paired="paired with GOTG's Sunshine" ;;
    1) paired="not paired with GOTG's Sunshine; run: gotg stream host" ;;
    2) paired="unknown: this bridge is older than this gotg; run: gotg stream host" ;;
    *) paired="unknown (the bridge is not running)" ;;
  esac
  printf '%-10s %s\n' browser "$paired"
  printf '%-10s %s\n' offers "$(stream_bridge_offers)"
  printf '%-10s %s\n' reach "$(stream_bridge_reach "$name")"
}

stream_bridge_reach() {
  local name="$1" out http said
  out="$(mktemp)"
  http="$(service_curl -sS --max-time 20 -o "$out" -w '%{http_code}' \
    "$(service_url)/stream/play/$name/reach" 2>/dev/null)" || http=000
  said="$(cat "$out")"
  rm -f "$out"
  if [[ "$http" != 200 ]]; then
    printable "unknown: the service answered HTTP $http $(jq -r '.error // empty' <<<"$said" 2>/dev/null || true)"
    echo
  elif [[ "$(jq -r '.reachable' <<<"$said")" == true ]]; then
    printable "$(jq -r '"the service reaches the gate at \(.address):\(.port), UDP \(.udp)"' <<<"$said")"
    echo
  else
    printable "not reachable: $(jq -r .error <<<"$said")"
    echo
    printf '%-10s %s\n' "" "a firewall here must let in TCP $STREAM_BRIDGE_GATE from the GOTG service and UDP $STREAM_BRIDGE_UDP from browsers"
  fi
}
