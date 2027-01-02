# shellcheck shell=bash
# This machine as the device in your hands: GOTG's own Moonlight, paired through
# the service, and one game streamed from a host (docs/streaming-per-game.md §4).

# `gotg stream play`'s exit statuses: what the picker turns into a sentence.
# The sentence itself is play's last line on stdout.
STREAM_PLAY_OK=0
STREAM_PLAY_UNREACHABLE=3 # the GOTG service did not answer
STREAM_PLAY_NO_HOST=4     # no such host of yours is on
STREAM_PLAY_CANNOT=5      # the host does not run the game (protocol, platform, not installed)
STREAM_PLAY_BUSY=6        # the host is busy or locked
STREAM_PLAY_SAVES=7       # this machine's saves did not go up: nothing was started
STREAM_PLAY_PAIR=8        # the host did not pair with this Moonlight
STREAM_PLAY_REFUSED=9     # the host refused the request; the reason is the sentence
STREAM_PLAY_UNCLAIMED=10  # Moonlight ran, but the host never took the request
STREAM_PLAY_MOONLIGHT=11  # Moonlight is missing or could not stream
STREAM_PLAY_NOT_PULLED=12 # played, but the host's saves did not come back here
STREAM_PLAY_NO_ANSWER=13  # none of the host's addresses answered

STREAM_CLIENT_PROTOCOL=1
# Moonlight pairing again within a minute of an unfinished one gets Sunshine's 409.
STREAM_PAIR_COOLDOWN="${GOTG_STREAM_PAIR_COOLDOWN:-60}"
# Seconds each of a host's addresses gets to answer before the next is tried.
STREAM_PROBE_TIMEOUT="${GOTG_STREAM_PROBE_TIMEOUT:-2}"

stream_client_root() { printf '%s' "${GOTG_STREAM_CLIENT_ROOT:-$GOTG_STATE_DIR/stream-client}"; }
stream_moonlight() { printf '%s' "${GOTG_MOONLIGHT:-$(stream_client_root)/bin/gotg-moonlight}"; }
# Its own config, so its keys are GOTG's and a person's own Moonlight is never touched.
stream_moonlight_home() { printf '%s/moonlight' "$(stream_conf_dir)"; }
stream_moonlight_conf() { printf '%s/Moonlight Game Streaming Project/Moonlight.conf' "$(stream_moonlight_home)"; }
stream_client_log() { printf '%s' "$GOTG_STATE_DIR/stream-client.log"; }
stream_pair_mark() { printf '%s' "$GOTG_STATE_DIR/stream-client-pairing"; }

stream_client_build() {
  local library="${1:-}" err rc=0
  [[ -n "$library" ]] || library="$(stream_library)"
  log "building stream-client (Moonlight) from $library"
  err="$(mktemp)"
  "$(nix_bin)" build "$library#stream-client" -o "$(stream_client_root)" --max-jobs 2 --cores 4 2>"$err" || rc=$?
  if ((rc)) && grep -q "does not provide attribute.*stream-client" "$err"; then
    warn "this library's gotg is older than this command and has no stream-client; run: gotg update"
  elif ((rc)); then
    tail -n 20 "$err" >&2
  fi
  rm -f "$err"
  return "$rc"
}

# `gotg update` moves Moonlight's root with the others, once there is one.
stream_client_update_root() {
  local library="$1"
  [[ -L "$(stream_client_root)" ]] || return 0
  "$(nix_bin)" build "$library#stream-client" -o "$(stream_client_root)" --max-jobs 2 --cores 4 >&2 || return 1
  log "stream-client: up to date"
}

stream_client() {
  [[ $# -eq 0 ]] || die "usage: gotg stream client"
  stream_client_build || die "could not build stream-client"
  foreign_gl_from "$(stream_client_root)/share/gotg/foreign-gl"
  success "Moonlight is at $(stream_client_root); gotg stream play <host> <platform>/<id> uses it"
}

stream_client_ensure() {
  [[ -x "$(stream_moonlight)" ]] || stream_client_build >&2 || return 1
  [[ -x "$(stream_moonlight)" ]] || return 1
  foreign_gl_from "$(stream_client_root)/share/gotg/foreign-gl" >&2
}

# Run in the background; env execs, so $! is Moonlight itself, or the bwrap it runs
# under (stream_moonlight_term). No screen keyboard: under Steam, SDL opens Steam's
# whenever text input is on, and sdl2-compat leaves it on for the whole stream.
stream_run_moonlight() {
  env ${STREAM_MOONLIGHT_ENV[@]+"${STREAM_MOONLIGHT_ENV[@]}"} SDL_ENABLE_SCREEN_KEYBOARD=0 \
    XDG_CONFIG_HOME="$(stream_moonlight_home)" \
    ${STREAM_MOONLIGHT_WRAP[@]+"${STREAM_MOONLIGHT_WRAP[@]}"} "$(stream_moonlight)" "$@" >>"$(stream_client_log)" 2>&1 &
}

# What Moonlight connects to: an IPv6 literal goes in brackets.
stream_host_target() {
  local address="$1" port="$2"
  [[ "$address" == *:* ]] && address="[$address]"
  printf '%s:%s' "$address" "$port"
}

# Reads Moonlight's [hosts]: each host's addresses with their ports (47989
# unless it says), and which hosts hold a certificate.
# shellcheck disable=SC2016 # awk, not shell
STREAM_MOONLIGHT_HOSTS_AWK='
  /^\[/ { inhosts = ($0 == "[hosts]"); next }
  !inhosts { next }
  match($0, /^[0-9]+\\(manual|local|remote|ipv6)(address|port)=/) {
    n = substr($0, 1, index($0, "\\") - 1); key = substr($0, index($0, "\\") + 1); key = substr(key, 1, index(key, "=") - 1)
    v = substr($0, index($0, "=") + 1); kind = key; sub(/(address|port)$/, "", kind)
    if (key ~ /address$/) addr[n, kind] = v; else at_port[n, kind] = v
    kinds[n, kind] = 1
  }
  match($0, /^[0-9]+\\srvcert=/) {
    n = substr($0, 1, index($0, "\\") - 1); v = substr($0, index($0, "=") + 1)
    if (v != "" && v != "@ByteArray()") cert[n] = 1
  }
'

# The host numbers in Moonlight's [hosts] at <port> and any of <address>...;
# with <certified>, only those it holds a certificate for. Two hosts on one
# address (a cluster's slots) differ by port.
stream_moonlight_hosts() {
  local certified="$1" port="$2"
  shift 2
  awk -v want="$*" -v port="$port" -v certified="$certified" "$STREAM_MOONLIGHT_HOSTS_AWK"'
    BEGIN { split(want, w, " "); for (i in w) wanted[w[i]] = 1 }
    END {
      for (k in kinds) {
        split(k, nk, SUBSEP); n = nk[1]; kind = nk[2]
        p = ((n, kind) in at_port) ? at_port[n, kind] : 47989
        if (addr[n, kind] in wanted && p == port && (!certified || n in cert)) print n
      }
    }
  ' "$(stream_moonlight_conf)" | sort -u
}

# Whether this Moonlight holds a certificate for the host at <port> and any of
# <address>..., written once a pairing completes. Any address, since Moonlight
# knows a host by its id.
stream_moonlight_paired() {
  [[ -f "$(stream_moonlight_conf)" ]] || return 1
  [[ -n "$(stream_moonlight_hosts 1 "$@")" ]]
}

# Drop the certificate Moonlight holds for the host at <port> and any of
# <address>...: the host no longer knows it, and a pairing is seen done by the
# certificate coming back. Another host on the same address keeps its own.
stream_moonlight_forget() {
  local conf drop
  conf="$(stream_moonlight_conf)"
  [[ -f "$conf" ]] || return 0
  drop="$(stream_moonlight_hosts 0 "$@" | paste -sd' ')"
  [[ -n "$drop" ]] || return 0
  awk -v drop="$drop" '
    BEGIN { split(drop, d, " "); for (i in d) gone[d[i]] = 1 }
    /^\[/ { inhosts = ($0 == "[hosts]") }
    inhosts && match($0, /^[0-9]+\\srvcert=/) && (substr($0, 1, index($0, "\\") - 1) in gone) { next }
    { print }
  ' "$conf" >"$conf.new" && mv "$conf.new" "$conf"
}

# <address> <port>: whether anything answers HTTP there, as Sunshine and Wolf
# do on serverinfo (unpaired too).
stream_host_answers() {
  local http
  http="$("${GOTG_STREAM_PROBE_CURL:-curl}" -s -o /dev/null -w '%{http_code}' \
    --max-time "$STREAM_PROBE_TIMEOUT" "http://$(stream_host_target "$1" "$2")/serverinfo" 2>/dev/null)" || true
  [[ "$http" =~ ^[1-5][0-9][0-9]$ ]]
}

# <port> <address>...: the first address that answers. One address is taken
# untried, so Moonlight's own error says what is wrong with it.
stream_pick_address() {
  local port="$1" a
  shift
  if (($# == 1)); then
    printf '%s' "$1"
    return 0
  fi
  for a in "$@"; do
    if stream_host_answers "$a" "$port"; then
      printf '%s' "$a"
      return 0
    fi
    log "$(stream_host_target "$a" "$port") did not answer within $STREAM_PROBE_TIMEOUT s"
  done
  return 1
}

# This screen's size: the external display when one is connected, else the panel.
stream_screen() {
  [[ -n "${GOTG_STREAM_RESOLUTION:-}" ]] && {
    printf '%s' "$GOTG_STREAM_RESOLUTION"
    return
  }
  local status dir mode panel="" external=""
  for status in "${GOTG_SYS:-/sys}"/class/drm/card*-*/status; do
    [[ -f "$status" && "$(cat "$status" 2>/dev/null)" == connected ]] || continue
    dir="$(dirname "$status")"
    mode="$(first_line <"$dir/modes" 2>/dev/null)"
    [[ "$mode" =~ ^[0-9]+x[0-9]+$ ]] || continue
    case "$(basename "$dir")" in
      # A built-in panel can be mounted portrait (the Deck's is 800x1280) and
      # shown rotated: a portrait stream would fill a third of it.
      *-eDP-* | *-LVDS-* | *-DSI-*)
        [[ "$mode" =~ ^([0-9]+)x([0-9]+)$ ]] && ((BASH_REMATCH[2] > BASH_REMATCH[1])) &&
          mode="${BASH_REMATCH[2]}x${BASH_REMATCH[1]}"
        [[ -n "$panel" ]] || panel="$mode"
        ;;
      *) [[ -n "$external" ]] || external="$mode" ;;
    esac
  done
  mode="${external:-$panel}"
  stream_capped "${mode:-1280x720}"
}

# <WxH> no taller than GOTG_STREAM_MAX_HEIGHT (1080), its shape kept: a 4K
# television streamed at 4K was 80 Mbps to decode and a game rendered at 4K
# on the host, and input lagged; the client's compositor scales 1080p up.
stream_capped() {
  local max="${GOTG_STREAM_MAX_HEIGHT:-1080}" w h
  [[ "$1" =~ ^([0-9]+)x([0-9]+)$ ]] || {
    printf '%s' "$1"
    return
  }
  w="${BASH_REMATCH[1]}" h="${BASH_REMATCH[2]}"
  if ((h > max)); then
    w=$(((w * max / h + 1) / 2 * 2)) h="$max"
  fi
  printf '%sx%s' "$w" "$h"
}

# <file> <game> [variant]: GET /stream/hosts?game=<game>[&variant=] into it,
# each host saying whether it has that one build; the HTTP status on stdout.
stream_fetch_hosts_for() {
  service_curl -sS --max-time 30 -o "$1" -w '%{http_code}' \
    "$(service_url)/stream/hosts?$(jq -rn --arg g "$2" --arg v "${3:-}" \
      '"game=\($g | @uri)" + (if $v == "" then "" else "&variant=\($v | @uri)" end)')" 2>/dev/null || printf '000'
}

# Why <host record> will not stream <game> [variant] now, as "<status> <sentence>", or nothing.
stream_host_refusal() {
  jq -r --arg game "$2${3:+ ($3)}" --argjson ours "$STREAM_CLIENT_PROTOCOL" \
    --argjson cannot "$STREAM_PLAY_CANNOT" --argjson busy "$STREAM_PLAY_BUSY" '
    ($game | split("/")[0]) as $platform |
    if .protocol < $ours then "\($cannot) \(.name) runs an older GOTG: update \(.name)"
    elif .protocol > $ours then "\($cannot) \(.name) runs a newer GOTG: update this machine"
    elif .busy == "locked" then "\($busy) \(.name) is locked"
    elif .busy != "" then "\($busy) \(.name) is busy: \(.busy)"
    elif (.game.runnable | not) then "\($cannot) \(.name) does not run \($platform)"
    elif (.game.installed or .builds_on_play) | not then "\($cannot) \($game) is not installed on \(.name)"
    else empty end' <<<"$1" | printable_lines
}

# The environment <game> [variant] plays in here, when it is built here; nothing
# when it is not, so there are no saves here to move. Fails when it cannot tell.
stream_played_here() {
  local game="$1" variant="$2" attr
  attr="$(
    config_load
    manifest_cached || manifest_ensure
    env_attr "$(manifest_find "$game")" "$variant"
  )" || return 1
  [[ -n "$attr" ]] || return 1
  if grep -qxF "$attr" < <(env_built_attrs); then printf '%s' "$attr"; fi
}

stream_client_saves() { "${GOTG_STREAM_SAVES_BIN:-$(stream_gotg)}" saves "$@" </dev/null >&2; }

# The client's overlay beside Moonlight; the host plays the clones it sends (docs/stream-controllers.md).
STREAM_PAD_SEATS=4
# Seconds for `moonlight quit`, and for a saves pull.
STREAM_QUIT_WAIT=20
STREAM_PULL_WAIT=60
# How long the host may take to say the request ended: its game's grace (8 s)
# and its saves push (up to 60 s), with room.
stream_settle() { printf '%s' "${GOTG_STREAM_SETTLE:-80}"; }
stream_client_overlay_start() {
  local game="$1" attr="$2" bin console key
  [[ "${GOTG_KILLSWITCH:-1}" != 0 ]] || return 0
  [[ -S "$(danstick_runtime_dir)/danstick.sock" ]] || return 0
  bin="$(killswitch_bin)" || bin=""
  [[ -n "$bin" && -x "$bin" ]] || return 0
  # Its Exit TERMs this script, then kills it after the grace: long enough for
  # the quit, the host's end and the saves pull that follow, or they are cut.
  local grace=$((STREAM_QUIT_WAIT + $(stream_settle) + STREAM_PULL_WAIT))
  local -a args=(--pid "$$" --grace-ms "$((grace * 1000))"
    --stream-seats "$STREAM_PAD_SEATS")
  console="$(killswitch_console "$attr" "${game%%/*}")"
  [[ ! "$console" =~ ^[A-Za-z0-9_-]+$ ]] || args+=(--platform "$console")
  key="$(killswitch_game "$attr")"
  [[ ! "$key" =~ ^[A-Za-z0-9_-][A-Za-z0-9_.-]*$ ]] || args+=(--game "$key")
  [[ ! "$attr" =~ ^[A-Za-z0-9_-][A-Za-z0-9_.-]*$ ]] || args+=(--attr "$attr")
  [[ "${GOTG_LEAVE:-}" != /* || ! -d "${GOTG_LEAVE%/*}" ]] || args+=(--leave "$GOTG_LEAVE")
  stream_pads_reset
  # Not our child: its Exit stops this script's tree, which would be its own.
  (GOTG_STREAM_SEATS_FILE="$(stream_seats_file)" "$bin" "${args[@]}" </dev/null >>"$(stream_client_log)" 2>&1 &)
  stream_clones_ready
}

# Until danstick's clones wear the 360 ids, so Moonlight's list holds them; a few seconds at most.
stream_clones_ready() {
  local t
  for ((t = 0; t < ${GOTG_STREAM_CLONES_WAIT:-50}; t++)); do
    danstick_clones_are_360 "$(danstick_sdl_config 2>/dev/null || true)" && return 0
    sleep 0.1
  done
  warn "danstick's controllers are not 360 pads yet; Moonlight may send the host none"
  return 1
}

# Last line on stdout is the sentence; the status says which kind.
stream_play_end() {
  local status="$1" sentence="$2"
  # The picker reads stdout; its log gets stderr. A terminal needs it once.
  if [[ ! -t 1 ]]; then
    if ((status == STREAM_PLAY_OK)); then success "$sentence"; else warn "$sentence"; fi
  fi
  printf '%s\n' "$sentence"
  exit "$status"
}

# <host name> <target> <address>...: a PIN through the host's inbox, then
# `moonlight pair` until it holds the host's certificate. Fails with the sentence on stdout.
stream_pair_through_service() {
  local name="$1" target="$2" mark at now pin out http error pid waited=0
  local wait="${GOTG_STREAM_PAIR_WAIT:-60}"
  shift 2
  mark="$(stream_pair_mark)"
  if [[ -f "$mark" ]]; then
    at="$(cat "$mark" 2>/dev/null)"
    now="$(date +%s)"
    if [[ "$at" =~ ^[0-9]+$ ]] && ((now - at < STREAM_PAIR_COOLDOWN)); then
      log "waiting $((STREAM_PAIR_COOLDOWN - (now - at))) s for the last pairing with $name to lapse"
      sleep "$((STREAM_PAIR_COOLDOWN - (now - at)))"
    fi
  fi
  pin="$(printf '%04d' "$(((RANDOM * 32768 + RANDOM) % 10000))")"
  out="$(mktemp)"
  http="$(stream_service_send POST "/stream/hosts/$name/pair" "$out" \
    "$(jq -nc --arg p "$pin" --arg c "$(stream_default_name)" '{pin: $p, client: $c}')")"
  error="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
  rm -f "$out"
  case "$http" in
    200) ;;
    000)
      printf 'could not reach the GOTG service to pair with %s\n' "$name"
      return 1
      ;;
    *)
      printf 'could not pair with %s: %s\n' "$name" "${error:-HTTP $http}"
      return 1
      ;;
  esac
  log "pairing this Moonlight with $name through the GOTG service"
  date +%s >"$mark"
  mkdir -p "$(stream_moonlight_home)"
  stream_run_moonlight pair "$target" --pin "$pin"
  pid=$!
  # Moonlight stays on "Pairing completed successfully" until OK is pressed;
  # its config gaining the host's certificate is the pairing done.
  while ! stream_moonlight_paired "${target##*:}" "$@"; do
    if ! kill -0 "$pid" 2>/dev/null || ((waited >= wait * 10)); then
      kill -TERM "$pid" 2>/dev/null || true
      wait "$pid" 2>/dev/null || true
      printf '%s did not take the PIN: is it on, with its stream host running?\n' "$name"
      return 1
    fi
    sleep 0.1
    waited=$((waited + 1))
  done
  kill -TERM "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  rm -f "$mark"
  log "paired with $name"
}

# <id> <state> [reason]: the client's own move on its request (only `ended`, to cancel).
stream_request_cancel() {
  stream_service_send POST "/stream/requests/$1" /dev/null '{"state": "ended", "reason": "the client gave up before the host took it"}' >/dev/null
}

stream_request_get() {
  service_curl -sS --max-time 20 "$(service_url)/stream/requests/$1" 2>/dev/null || true
}

stream_play() {
  local host="" game="" variant="" version="" resolution="" fps=""
  local usage="usage: gotg stream play <host> <platform>/<id> [variant] [--version v] [--resolution WxH] [--fps n]"
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --version | --resolution | --fps)
        [[ $# -ge 2 ]] || die "$1 needs a value"
        case "$1" in
          --version) version="$2" ;;
          --resolution) resolution="$2" ;;
          --fps) fps="$2" ;;
        esac
        shift 2
        ;;
      -*) die "unknown option: $1 ($usage)" ;;
      *)
        if [[ -z "$host" ]]; then
          host="$1"
        elif [[ -z "$game" ]]; then
          game="$1"
        elif [[ -z "$variant" ]]; then
          variant="$1"
        else
          die "$usage"
        fi
        shift
        ;;
    esac
  done
  [[ -n "$host" && "$game" == */* ]] || die "$usage"
  variant="$(stream_variant_of "$game" "$variant")"
  mkdir -p "$GOTG_STATE_DIR"
  # What was chosen in the overlay for this display, unless asked otherwise.
  local kind native preset saved_fps bitrate
  kind="$(stream_display_kind)"
  read -r preset saved_fps bitrate <<<"$(stream_settings_load "$kind")"
  if [[ -n "$resolution" || -n "${GOTG_STREAM_RESOLUTION:-}" ]]; then
    preset="" saved_fps=0 bitrate=0
    [[ -n "$resolution" ]] || resolution="$(stream_screen)"
    native="$resolution"
  else
    native="$(stream_native)"
    resolution="$(stream_preset_mode "$preset" "$native")"
  fi
  [[ "$resolution" =~ ^[0-9]{2,5}x[0-9]{2,5}$ ]] || die "--resolution is WxH, like 1280x800"
  local pick_fps="$saved_fps" pick_bitrate="$bitrate"
  ((saved_fps)) || saved_fps=""
  fps="${fps:-${saved_fps:-${GOTG_STREAM_FPS:-60}}}"
  ((bitrate)) || bitrate="$(stream_preset_bitrate "$preset")"
  [[ "$fps" =~ ^[0-9]{2,3}$ ]] || die "--fps is a number, like 60"
  stream_need_service

  local out http record why target address
  out="$(mktemp)"
  http="$(stream_fetch_hosts_for "$out" "$game" "$variant")"
  record="$(jq -c --arg n "$host" '.hosts[]? | select(.name == $n)' "$out" 2>/dev/null | first_line)"
  rm -f "$out"
  case "$http" in
    200) ;;
    000) stream_play_end "$STREAM_PLAY_UNREACHABLE" "could not reach the GOTG service at $(service_url)" ;;
    403) stream_play_end "$STREAM_PLAY_NO_HOST" "this account may not stream: ask the owner for the stream grant" ;;
    *) stream_play_end "$STREAM_PLAY_UNREACHABLE" "the GOTG service answered HTTP $http for the hosts" ;;
  esac
  [[ -n "$record" ]] || stream_play_end "$STREAM_PLAY_NO_HOST" "$(printable "$host") is not on: no machine of yours by that name is streaming"
  why="$(stream_host_refusal "$record" "$game" "$variant")"
  [[ -z "$why" ]] || stream_play_end "${why%% *}" "${why#* }"
  local port tried="" a
  local -a addresses
  port="$(jq -r .port <<<"$record")"
  # A service from before `addresses` lists only `address`.
  mapfile -t addresses < <(jq -r '(.addresses // [.address])[]' <<<"$record" | printable_lines)
  address="$(stream_pick_address "$port" "${addresses[@]}")" || {
    for a in "${addresses[@]}"; do tried+="${tried:+, }$(stream_host_target "$a" "$port")"; done
    stream_play_end "$STREAM_PLAY_NO_ANSWER" "$host did not answer at any of its addresses ($tried): is it on, and is this machine on its network or tailnet?"
  }
  target="$(stream_host_target "$address" "$port")"
  log "streaming from $host at $target"
  stream_tailnet_route "$address"

  stream_client_ensure ||
    stream_play_end "$STREAM_PLAY_MOONLIGHT" "Moonlight is not on this machine and could not be built: gotg stream client says why"

  # The host plays what the service has, so an older save there would win (§7).
  local attr said
  attr="$(stream_played_here "$game" "$variant")" ||
    stream_play_end "$STREAM_PLAY_SAVES" "could not tell which saves $game has here; nothing was started"
  if [[ -n "$attr" ]]; then
    stream_client_saves push "$attr" ||
      stream_play_end "$STREAM_PLAY_SAVES" "this machine's saves of $game did not go up, so $host would play an older one; nothing was started"
  fi

  if ! stream_moonlight_paired "$port" "${addresses[@]}"; then
    said="$(stream_pair_through_service "$host" "$target" "${addresses[@]}")" || stream_play_end "$STREAM_PLAY_PAIR" "$said"
  fi

  local id error
  out="$(mktemp)"
  http="$(stream_service_send POST /stream/requests "$out" "$(jq -nc --arg h "$host" --arg g "$game" \
    --arg v "$variant" --arg ver "$version" --arg c "$(stream_default_name)" \
    '{host: $h, game: $g, client: $c} + (if $v == "" then {} else {variant: $v} end)
      + (if $ver == "" then {} else {version: $ver} end)')")"
  error="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
  id="$(jq -r '.id // empty' "$out" 2>/dev/null)"
  rm -f "$out"
  case "$http" in
    200) [[ "$id" =~ ^[0-9a-f]{16}$ ]] || stream_play_end "$STREAM_PLAY_UNREACHABLE" "the GOTG service gave a request id that is not one" ;;
    000) stream_play_end "$STREAM_PLAY_UNREACHABLE" "could not reach the GOTG service at $(service_url)" ;;
    404) stream_play_end "$STREAM_PLAY_NO_HOST" "$host is not on any more" ;;
    409) [[ "$error" == *busy* ]] && stream_play_end "$STREAM_PLAY_BUSY" "$error"
      stream_play_end "$STREAM_PLAY_CANNOT" "${error:-$host will not take the request}" ;;
    *) stream_play_end "$STREAM_PLAY_REFUSED" "the GOTG service refused the request (HTTP $http)${error:+: $error}" ;;
  esac

  stream_client_overlay_start "$game" "$attr" || true

  local rc retried=0
  while :; do
    rc=0
    STREAM_LIVE=("$host" "$kind" "$native" "$preset" "$id" "$pick_fps" "$pick_bitrate")
    stream_play_moonlight "$target" "$resolution" "$fps" "${bitrate:-0}" || rc=$?
    # A host whose pairing went (its Sunshine state wiped): pair again, once.
    ((rc == 2 && !retried)) || break
    retried=1
    stream_moonlight_forget "$port" "${addresses[@]}"
    said="$(stream_pair_through_service "$host" "$target" "${addresses[@]}")" || {
      stream_request_cancel "$id"
      stream_play_end "$STREAM_PLAY_PAIR" "$said"
    }
  done

  local state reason settle t
  settle="$(stream_settle)"
  for ((t = 0; ; t++)); do
    record="$(stream_request_get "$id")"
    state="$(jq -r '.state // empty' <<<"$record" 2>/dev/null || true)"
    reason="$(printable "$(jq -r '.reason // empty' <<<"$record" 2>/dev/null || true)")"
    if [[ "$state" != claimed && "$state" != playing ]] || ((t >= settle * 2)); then break; fi
    sleep 0.5
  done

  local status sentence
  case "$state" in
    ended) status="$STREAM_PLAY_OK" sentence="played $game on $host${reason:+: $reason}" ;;
    refused) status="$STREAM_PLAY_REFUSED" sentence="$host refused $game: ${reason:-no reason given}" ;;
    pending)
      stream_request_cancel "$id"
      if ((rc)); then
        status="$STREAM_PLAY_MOONLIGHT" sentence="Moonlight could not stream from $host ($(stream_moonlight_said))"
      else
        status="$STREAM_PLAY_UNCLAIMED" sentence="$host never started $game: its \"$STREAM_GAME_APP\" did not take the request"
      fi
      ;;
    claimed)
      # Never playing: Moonlight failed after the host's prep claimed it.
      if ((rc)); then
        status="$STREAM_PLAY_MOONLIGHT" sentence="Moonlight could not stream from $host ($(stream_moonlight_said))"
      else
        status="$STREAM_PLAY_OK" sentence="the stream from $host closed; $host is still ending $game"
      fi
      ;;
    playing) status="$STREAM_PLAY_OK" sentence="the stream from $host closed; $host is still ending $game" ;;
    *) status="$STREAM_PLAY_UNREACHABLE" sentence="the stream ended, but the GOTG service did not say how" ;;
  esac
  if [[ -n "$attr" && "$state" != pending ]] && ! stream_client_saves pull "$attr"; then
    ((status != STREAM_PLAY_OK)) || {
      status="$STREAM_PLAY_NOT_PULLED"
      sentence="played $game on $host, but its saves did not come back here: gotg saves pull $game"
    }
  fi
  stream_play_end "$status" "$sentence"
}

# Moonlight's last words in its log, for a sentence.
stream_moonlight_said() {
  local line
  line="$(grep -v '^[[:space:]]*$' "$(stream_client_log)" 2>/dev/null | tail -n 1 | cut -c1-120)"
  printable "${line:-no output}"
}

# Whether a display other than the built-in panel is connected.
stream_external_display() {
  [[ -z "${GOTG_EXTERNAL_DISPLAY:-}" ]] || {
    [[ "$GOTG_EXTERNAL_DISPLAY" == 1 ]]
    return
  }
  local status
  for status in "${GOTG_SYS:-/sys}"/class/drm/card*-*/status; do
    case "$status" in *-eDP-* | *-LVDS-* | *-DSI-*) continue ;; esac
    [[ -f "$status" && "$(cat "$status" 2>/dev/null)" == connected ]] && return 0
  done
  return 1
}

# Every pad Moonlight sees is a host player: a Deck in hand sends one (a clone
# and Steam's wrapper of it were players 2 and 3 in GTA VI). GOTG_STREAM_PADS=one|many.
stream_moonlight_pad_flags() {
  local pads="${GOTG_STREAM_PADS:-}"
  if [[ -z "$pads" ]]; then
    pads=many
    [[ "$(logs_machine)" != deck ]] || stream_external_display || pads=one
  fi
  case "$pads" in
    one) printf '%s\n' --no-multi-controller ;;
    *) printf '%s\n' --multi-controller ;;
  esac
  printf '%s\n' --no-swap-gamepad-buttons
}

# V-Sync holds each frame for the next refresh, up to a frame of lag; docked,
# the Deck's gamescope composites without tearing. GOTG_STREAM_VSYNC=on|off.
stream_moonlight_vsync_flags() {
  local vsync="${GOTG_STREAM_VSYNC:-}"
  if [[ -z "$vsync" ]]; then
    vsync=on
    ! stream_external_display || vsync=off
  fi
  case "$vsync" in
    off) printf '%s\n' --no-vsync --no-frame-pacing ;;
    *) printf '%s\n' --vsync ;;
  esac
}

# <address>: warn when a tailnet path is DERP-relayed (87 ms off-site, E5);
# the pings also nudge Tailscale towards a direct path before Moonlight starts.
stream_tailnet_route() {
  local address="$1" said
  [[ "$address" =~ ^100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\. || "$address" == fd7a:115c:a1e0:* ]] || return 0
  said="$("${GOTG_TAILSCALE:-tailscale}" ping -c "${GOTG_STREAM_PING_COUNT:-5}" --timeout 2s "$address" 2>/dev/null |
    grep '^pong' | tail -n 1)" || said=""
  [[ -n "$said" ]] || return 0
  if [[ "$said" =~ via\ DERP\(([^\)]*)\)\ in\ ([0-9.]+m?s) ]]; then
    warn "$address is reached through Tailscale's relay (DERP ${BASH_REMATCH[1]}, ${BASH_REMATCH[2]}), not directly: input will lag. A direct path needs UDP to reach one end (tailscale netcheck says why)"
  elif [[ "$said" =~ in\ ([0-9.]+m?s) ]]; then
    log "tailnet path to $address is direct, ${BASH_REMATCH[1]}"
  fi
}

# Whether to hide the wired 360's ids, which danstick's clones wear: under Steam
# Input a real 360 pad arrives as Steam's virtual pad anyway.
stream_hide_clones() {
  [[ -n "${SteamVirtualGamepadInfo:-}${SDL_GAMECONTROLLER_IGNORE_DEVICES:-}" ]] ||
    [[ -S "${XDG_RUNTIME_DIR:-/tmp}/danstick/danstick.sock" ]]
}

# Whether danstick's clones are 360 pads now (stream_client_overlay_start), so
# Moonlight can be shown them and nothing else.
stream_sends_clones() {
  [[ -S "$(danstick_runtime_dir)/danstick.sock" ]] &&
    danstick_clones_are_360 "$(danstick_sdl_config 2>/dev/null || true)"
}

# Every gamepad Moonlight opens is a host player, and SDL opens all of Steam's virtual pads
# when Steam allows it: Moonlight sees a link per seated clone instead (docs/stream-controllers.md).
STREAM_SEAT_NODE_BASE=9000
# Steam's lists, and the variable that lets Steam's own pads past them.
STREAM_STEAM_PAD_ENV=(-u SDL_GAMECONTROLLER_IGNORE_DEVICES -u SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT
  -u SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD -u SteamVirtualGamepadInfo)

stream_pads_dir() {
  if [[ -n "${XDG_RUNTIME_DIR:-}" ]]; then
    printf '%s/gotg/stream-pads' "$XDG_RUNTIME_DIR"
  else
    printf '%s/stream-pads' "$GOTG_STATE_DIR"
  fi
}
# What the client's overlay writes: [{seat, clone, pad}] for each seat on the air (sending.rs).
stream_seats_file() { printf '%s/seats.json' "$(stream_pads_dir)"; }
stream_bwrap() { printf '%s' "${GOTG_BWRAP:-$(stream_client_root)/bin/gotg-bwrap}"; }

stream_pads_reset() {
  local dir
  dir="$(stream_pads_dir)"
  rm -rf "$dir"
  mkdir -p "$dir/links" "$dir/real"
  chmod 700 "$dir"
}

# <eventN>: whether that node is one of danstick's 360 clones, not a pad of its own.
stream_pads_is_clone() {
  local device="${GOTG_SYS:-/sys}/class/input/$1/device" name vendor
  name="$(cat "$device/name" 2>/dev/null)" || return 1
  vendor="$(cat "$device/id/vendor" 2>/dev/null)" || return 1
  [[ "$name" == "danstick Player "* && "$vendor" == 045e ]]
}

# The links Moonlight sees, made to match the seats file; says what is sent when it changes.
stream_pads_sync() {
  local dir seats links seat node pad link said
  dir="$(stream_pads_dir)"
  seats="$(stream_seats_file)"
  links="$dir/links"
  [[ -d "$links" ]] || return 0
  # Four times a second while Moonlight runs: nothing to do unless the overlay wrote.
  [[ ! -e "$dir/synced" || "$seats" -nt "$dir/synced" ]] || return 0
  touch "$dir/synced"
  local -A keep=()
  local -a sent=()
  if [[ -f "$seats" ]]; then
    while IFS=$'\t' read -r seat node pad; do
      [[ "$seat" =~ ^[1-9][0-9]?$ && "$node" =~ ^event[0-9]+$ ]] || continue
      if ! stream_pads_is_clone "$node"; then
        warn "seat $seat's clone $node is not one of danstick's; Moonlight is not shown it"
        continue
      fi
      link="event$((STREAM_SEAT_NODE_BASE + seat))"
      keep[$link]=1
      [[ "$(readlink "$links/$link" 2>/dev/null)" == "$dir/real/$node" ]] || ln -sfn "$dir/real/$node" "$links/$link"
      sent+=("$(printable "${pad:-a pad}") as player $seat")
    done < <(jq -r '.[]? | [.seat, ((.clone // "") | ltrimstr("/dev/input/")), (.pad // "")] | @tsv' "$seats" 2>/dev/null)
  fi
  for link in "$links"/event*; do
    [[ -L "$link" && -z "${keep[${link##*/}]:-}" ]] && rm -f "$link"
  done
  said="sending ${#sent[@]} pad(s)"
  local i
  for ((i = 0; i < ${#sent[@]}; i++)); do
    if ((i)); then said+=", ${sent[i]}"; else said+=": ${sent[i]}"; fi
  done
  [[ "$(cat "$dir/sending" 2>/dev/null)" != "$said" ]] || return 0
  printf '%s\n' "$said" >"$dir/sending"
  log "$said"
  printf 'gotg: %s\n' "$said" >>"$(stream_client_log)"
}

# The bwrap that runs Moonlight over those links, one argument a line; nothing when it cannot.
stream_pads_isolation() {
  local bwrap dir
  bwrap="$(stream_bwrap)"
  dir="$(stream_pads_dir)"
  if [[ ! -x "$bwrap" ]]; then
    warn "no bwrap beside Moonlight (run: gotg update); it will send the empty seats' clones too"
    return 1
  fi
  if ! "$bwrap" --dev-bind / / true 2>/dev/null; then
    warn "bwrap cannot make a namespace here; Moonlight will send the empty seats' clones too"
    return 1
  fi
  # The real nodes stay reachable under real/, which only the links name.
  printf '%s\n' "$bwrap" --die-with-parent --dev-bind / / \
    --dev-bind "${GOTG_DEV_INPUT:-/dev/input}" "$dir/real" --bind "$dir/links" /dev/input --
}

# What Moonlight was shown, while a stream is on: for `gotg stream status`.
stream_pads_said() { cat "$(stream_pads_dir)/sending" 2>/dev/null; }

# <pid>: TERM Moonlight, through the bwrap it may run under (whose own TERM would kill it outright).
stream_moonlight_term() {
  local pid="$1" kids=()
  read -r -a kids <"/proc/$pid/task/$pid/children" 2>/dev/null || true
  if ((${#kids[@]})) && [[ "$(cat "/proc/$pid/comm" 2>/dev/null)" == *bwrap* ]]; then
    kill -TERM "${kids[@]}" 2>/dev/null || true
  else
    kill -TERM "$pid" 2>/dev/null || true
  fi
}

# <target> <WxH> <fps> <kbps or 0>: Moonlight until it exits; 2 when the host does not
# know it. A pick from the overlay restarts Moonlight, which resumes the host's app, so
# there is no --quit-after: the app is quit on the way out (docs/stream-settings.md).
stream_play_moonlight() {
  local target="$1" resolution="$2" fps="$3" bitrate="${4:-0}" pid rc=0 from start picked
  local host="${STREAM_LIVE[0]:-}" kind="${STREAM_LIVE[1]:-}" native="${STREAM_LIVE[2]:-$2}"
  local preset="${STREAM_LIVE[3]:-}" id="${STREAM_LIVE[4]:-}" launched="$2" quitting=0 reconnecting=0 tick=0
  local picks="${STREAM_LIVE[5]:-0} ${STREAM_LIVE[6]:-0}" save stepped=0
  from=0
  [[ ! -f "$(stream_client_log)" ]] || from="$(wc -l <"$(stream_client_log)")"
  local -a pads
  mapfile -t pads < <(stream_moonlight_pad_flags)
  local -a vsync
  mapfile -t vsync < <(stream_moonlight_vsync_flags)
  local hidden="${STREAM_GAMECONTROLLER_IGNORE_DEVICES:-}" only="${STREAM_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT:-}"
  local -a STREAM_MOONLIGHT_ENV=() STREAM_MOONLIGHT_WRAP=()
  if [[ -z "$hidden$only" ]] && stream_sends_clones; then
    # The seated clones alone. Steam's own ignore list names the 360 ids it wraps, clones included.
    only=0x045e/0x028e
    # SDL drops a press made while Moonlight's window lacks keyboard focus, which Steam
    # has in Game Mode; danstick holds a clone back while the menu or Steam's overlay is up.
    STREAM_MOONLIGHT_ENV=("${STREAM_STEAM_PAD_ENV[@]}" SDL_JOYSTICK_HIDAPI=0 SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS=1)
    if mapfile -t STREAM_MOONLIGHT_WRAP < <(stream_pads_isolation) && ((${#STREAM_MOONLIGHT_WRAP[@]})); then
      # inotify on the links, not udev, which names the real nodes.
      STREAM_MOONLIGHT_ENV+=(SDL_JOYSTICK_DISABLE_UDEV=1 "GOTG_MOONLIGHT_SEAT_NODES=$STREAM_SEAT_NODE_BASE")
      stream_pads_sync
    fi
  elif [[ -z "$hidden" ]] && stream_hide_clones; then
    hidden=0x045e/0x028e
  fi
  trap 'quitting=1; stream_moonlight_term "$pid"' TERM INT HUP
  while :; do
    start="$(wc -l 2>/dev/null <"$(stream_client_log)" || echo 0)"
    [[ -z "$host" ]] || stream_live_state "$host" "$kind" "$native" "$preset" "$resolution" "$fps" "$bitrate" "$launched" "$reconnecting" "$picks" "$stepped"
    local -a rate=()
    ((bitrate == 0)) || rate=(--bitrate "$bitrate")
    STREAM_GAMECONTROLLER_IGNORE_DEVICES="$hidden" \
      STREAM_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT="$only" \
      stream_run_moonlight stream "$target" "$STREAM_GAME_APP" --display-mode fullscreen \
      --resolution "$resolution" --fps "$fps" "${rate[@]}" "${vsync[@]}" "${pads[@]}" --no-quit-after
    pid=$!
    picked=""
    while kill -0 "$pid" 2>/dev/null; do
      ((${#STREAM_MOONLIGHT_WRAP[@]} == 0)) || stream_pads_sync
      if [[ -n "$host" ]] && ((!quitting)) && picked="$(stream_live_take_apply)"; then
        break
      fi
      if [[ -n "$host" ]] && ((tick++ % 4 == 0)); then
        stream_live_put "$(stream_live_dir)/stats.json" "$(stream_stats_from_log "$start")"
        # Back on screen: the host need not hold the game any more.
        if ((reconnecting)) && grep -q 'Video stream is' < <(tail -n "+$((start + 1))" "$(stream_client_log)"); then
          reconnecting=0
          stream_live_state "$host" "$kind" "$native" "$preset" "$resolution" "$fps" "$bitrate" "$launched" 0 "$picks" "$stepped"
          stream_request_hold "$id" 0 || true
        fi
      fi
      sleep 0.25
    done
    if [[ -z "$picked" ]]; then
      wait "$pid" && rc=0 || rc=$?
      break
    fi
    read -r preset fps bitrate save <<<"$picked"
    picks="$fps $bitrate"
    # An automatic step is for this stream, not this display's choice; the overlay's Auto still steers it.
    stepped=0
    if [[ "$save" == false ]]; then stepped=1; else stream_settings_save "$kind" "$preset" "$fps" "$bitrate"; fi
    resolution="$(stream_preset_mode "$preset" "$native")"
    ((fps)) || fps="${GOTG_STREAM_FPS:-60}"
    ((bitrate)) || bitrate="$(stream_preset_bitrate "$preset")"
    bitrate="${bitrate:-0}"
    log "stream settings: $preset, ${resolution}@${fps}${bitrate:+, $bitrate kbps}; reconnecting"
    reconnecting=1
    stream_request_hold "$id" "$STREAM_RECONNECT_HOLD" || warn "could not ask $host to hold the game"
    stream_live_state "$host" "$kind" "$native" "$preset" "$resolution" "$fps" "$bitrate" "$launched" 1 "$picks" "$stepped"
    stream_moonlight_term "$pid"
    wait "$pid" 2>/dev/null || true
  done
  trap - TERM INT HUP
  stream_latency_summary "$from"
  [[ -z "$host" ]] || stream_live_clear
  if grep -q 'has not been paired' < <(tail -n "+$((from + 1))" "$(stream_client_log)" 2>/dev/null); then
    return 2
  fi
  stream_quit_if_playing "$target" "$id"
  return $((rc ? 1 : 0))
}

# Moonlight gone with the host's app still on it (closed, or the picker gave up):
# quit the app, as --quit-after did.
stream_quit_if_playing() {
  local target="$1" id="$2" state pid waited=0
  [[ -n "$id" ]] || return 0
  state="$(stream_request_get "$id" | jq -r '.state // empty' 2>/dev/null || true)"
  [[ "$state" == claimed || "$state" == playing ]] || return 0
  stream_run_moonlight quit "$target"
  pid=$!
  while kill -0 "$pid" 2>/dev/null && ((waited++ < STREAM_QUIT_WAIT * 10)); do sleep 0.1; done
  kill -TERM "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}
