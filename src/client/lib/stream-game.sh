# shellcheck shell=bash
# One game streamed from a personal host: the "GOTG game" app, the display and
# sink it plays into, the v2 beat and the host inbox (docs/streaming-per-game.md).

STREAM_PROTOCOL=1
STREAM_SINK=gotg-stream
STREAM_GAME_APP="GOTG game"
# Sunshine's group SIGTERM waits this long before its SIGKILL: the game's
# grace, the hard stop and the saves push (STREAM_GAME_PUSH_SECONDS).
# shellcheck disable=SC2034 # read by stream_sunshine_files, in cmd-stream.sh
STREAM_GAME_EXIT_TIMEOUT=90
# A closed stream: the kill switch's Exit gets this long, then gamescope's group goes.
STREAM_GAME_GRACE="${GOTG_STREAM_GAME_GRACE:-8}"
STREAM_GAME_PUSH_SECONDS=60
# With nobody watching, a game ends after this long at most (--end-after can say less).
# shellcheck disable=SC2034 # read by stream_watch, in cmd-stream.sh
STREAM_GAME_END_AFTER="${GOTG_STREAM_GAME_END_AFTER:-10}"

stream_game_log() { printf '%s' "$GOTG_STATE_DIR/stream-game.log"; }

# A credential's user name at the service, or "unknown".
stream_whoami() {
  local said
  said="$(service_curl -sS --max-time 10 "$(service_url)/auth/whoami" 2>/dev/null)" || said=""
  said="$(jq -r '.user // .name // empty' <<<"$said" 2>/dev/null || true)"
  printable "${said:-unknown}"
}

# The console's picture as "w h", for platforms whose shape is known; a game
# is letterboxed to it rather than stretched to the client's window.
stream_game_aspect() {
  case "$1" in
    gba) echo "3 2" ;;
    gb | gbc) echo "10 9" ;;
    nds) echo "2 3" ;;
    3ds) echo "5 6" ;;
    nes | snes | n64 | genesis | psx | ps2 | gamecube | wii) echo "4 3" ;;
    wiiu | switch | ps4 | xboxseries) echo "16 9" ;;
  esac
}

# <W> <H> <platform>: the game's own size inside the client's, as gamescope's
# -w/-h; nothing when the platform's shape is unknown (it fills the window).
stream_game_inner() {
  local W="$1" H="$2" a aw ah w h
  a="$(stream_game_aspect "$3")"
  [[ -n "$a" ]] || return 0
  read -r aw ah <<<"$a"
  w=$W h=$((W * ah / aw))
  ((h <= H)) || { h=$H w=$((H * aw / ah)); }
  printf '%s %s' "$((w / 2 * 2))" "$((h / 2 * 2))"
}

stream_sink_before_file() { printf '%s' "$GOTG_STATE_DIR/stream-sink-before"; }
stream_sessions_dir() { printf '%s' "${GOTG_STREAM_DIR:-${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/gotg-stream}"; }
stream_gamescope() { printf '%s' "${GOTG_GAMESCOPE:-$(stream_root)/bin/gamescope}"; }

# The backend root's pactl, then the desktop's.
stream_pactl() {
  if [[ -n "${GOTG_PACTL:-}" ]]; then
    [[ ! -x "$GOTG_PACTL" ]] || printf '%s' "$GOTG_PACTL"
  elif [[ -x "$(stream_root)/bin/pactl" ]]; then
    printf '%s' "$(stream_root)/bin/pactl"
  else
    command -v pactl 2>/dev/null || true
  fi
}

# <method> <path> <out> <json body>: the HTTP status on stdout. The body goes
# through a file: service_curl's stdin is its token.
stream_service_send() {
  local method="$1" path="$2" out="$3" body="$4" file http
  file="$(mktemp)"
  printf '%s' "$body" >"$file"
  http="$(service_curl -sS --max-time 30 -o "$out" -w '%{http_code}' -X "$method" \
    -H 'Content-Type: application/json' --data-binary @"$file" "$(service_url)$path")" || http=000
  rm -f "$file"
  printf '%s' "$http"
}

# The same, as the host's owner: what the registry and the inbox are told.
stream_owner_send() { (stream_as_owner && stream_service_send "$@"); }

# The null sink every app plays into and Sunshine records from, so the
# desk's sounds stay on the desk and out of the stream (E3).
stream_sink_ensure() {
  local pactl
  pactl="$(stream_pactl)"
  [[ -n "$pactl" ]] || return 1
  "$pactl" list short sinks 2>/dev/null | awk -v s="$STREAM_SINK" '$2 == s { found = 1 } END { exit !found }' &&
    return 0
  "$pactl" load-module module-null-sink "sink_name=$STREAM_SINK" "sink_properties=device.description=GOTG-stream" \
    >/dev/null 2>&1 || {
    warn "could not make the $STREAM_SINK sink; a stream carries the desk's sound"
    return 1
  }
}

stream_sink_have() {
  local pactl
  pactl="$(stream_pactl)"
  [[ -n "$pactl" ]] &&
    "$pactl" list short sinks 2>/dev/null | awk -v s="$STREAM_SINK" '$2 == s { found = 1 } END { exit !found }'
}

# Sunshine makes its own sink the default at every stream start, whatever
# audio_sink says (E3): the desk went silent. Its log line is the cue.
stream_sink_save() {
  local pactl now
  pactl="$(stream_pactl)"
  [[ -n "$pactl" ]] || return 0
  now="$("$pactl" get-default-sink 2>/dev/null | first_line || true)"
  [[ -n "$now" && "$now" != sink-sunshine-* && "$now" != "$STREAM_SINK" ]] || return 0
  printf '%s\n' "$now" >"$(stream_sink_before_file)"
}

stream_sink_restore() {
  local pactl before
  pactl="$(stream_pactl)"
  [[ -f "$(stream_sink_before_file)" ]] || return 0
  before="$(first_line <"$(stream_sink_before_file)")"
  [[ -n "$pactl" && "$before" =~ ^[A-Za-z0-9_.:@-]{1,200}$ ]] || return 0
  [[ "$("$pactl" get-default-sink 2>/dev/null | first_line || true)" != "$before" ]] || return 0
  if "$pactl" set-default-sink "$before" >/dev/null 2>&1; then
    log "gave the desk its sound back: default sink $before"
  else
    warn "could not give the desk its default sink $before back"
  fi
  return 0
}

# <sink Sunshine made the default>: its recording, moved onto the monitor it
# records. PipeWire lets a recording follow the default sink, so giving the desk
# its sink back took the recording to the desk's monitor and the stream was
# silent; a moved one stays. Sunshine records audio_sink whichever it made default.
stream_capture_pin() {
  local pactl sink="$1" id
  pactl="$(stream_pactl)"
  [[ -n "$pactl" ]] || return 0
  [[ "$sink" == "$STREAM_SINK" || "$sink" == sink-sunshine-* ]] || return 0
  ! stream_sink_have || sink="$STREAM_SINK"
  while IFS= read -r id; do
    "$pactl" move-source-output "$id" "$sink.monitor" >/dev/null 2>&1 ||
      warn "could not keep the stream's recording $id on $sink: the stream may be silent"
  done < <("$pactl" list source-outputs 2>/dev/null | awk '
    /^Source Output #/ { id = substr($3, 2) }
    /application\.name = "sunshine"/ { print id }')
  return 0
}

# What this host can play: an environment for each platform the client
# ships, given a display of its own and gamescope; none without them.
stream_platforms() {
  if [[ -z "$(stream_headless)" || ! -x "$(stream_gamescope)" ]]; then
    printf '[]'
    return
  fi
  local f p
  {
    for f in "$GOTG_ENV_DIR"/*.nix "$GOTG_ENV_DIR"/games/*/; do
      [[ -e "$f" ]] || continue
      p="${f%/}"
      p="${p##*/}"
      p="${p%.nix}"
      [[ "$p" != default && "$p" != foreign-gl && "$p" =~ $GOTG_PLATFORM_RE ]] || continue
      printf '%s\n' "$p"
    done
  } | LC_ALL=C sort -u | head -n 64 | jq -Rn '[inputs]'
}

# A port that extracts its assets on first run behind a keyboard-and-mouse
# dialog (qa_require_bootstrap's test), and has not yet, or will again since
# its version moved: a stream could show the dialog but never answer it.
stream_needs_first_run() {
  local lattr="$1" spec attr env bin want state have
  spec="$(library_games_dir)/$lattr/share/gotg/spec.json"
  [[ -f "$spec" ]] || return 1
  attr="$(jq -r '.attr // empty' "$spec")"
  env="$(jq -r '.env // empty' "$spec")"
  bin="$env/bin/gotg-play"
  grep -q 'gotg-extract.z64' "$bin" 2>/dev/null || return 1
  [[ "$attr" =~ $GOTG_ATTR_RE ]] || return 0
  state="$(env_state_dir "$attr")"
  find "$state" -name '*.o2r' -print -quit 2>/dev/null | grep . >/dev/null || return 0
  # The launcher removes an archive stamped by another version of the port.
  want="$(sed -n 's/.*harkinian_stamp" 2>\/dev\/null)" != "\([^"]*\)".*/\1/p' "$bin" | first_line)"
  [[ -n "$want" ]] || return 1
  have="$(find "$state" -name .gotg-archive-version -exec cat {} \; -quit 2>/dev/null)"
  [[ "$have" != "$want" ]]
}

# Installed builds as platform/region.name[.variant], one per root under games/:
# a mod says nothing of the plain game. One needing a first run here is left out.
stream_installed_keys() {
  local attr
  while IFS= read -r attr; do
    stream_needs_first_run "$attr" && continue
    printf '%s/%s\n' "${attr%%.*}" "${attr#*.}"
  done < <(library_root_attrs) | LC_ALL=C sort -u
}

# <platform.region.name>: the variants built here, comma-separated ("plain" for the game itself).
stream_built_variants() {
  local attr
  while IFS= read -r attr; do
    if [[ "$attr" == "$1" ]]; then
      echo plain
    elif [[ "$attr" == "$1".* ]]; then
      echo "${attr#"$1".}"
    fi
  done < <(library_root_attrs) | LC_ALL=C sort | paste -sd, | sed 's/,/, /g'
}

stream_games_hash() { stream_installed_keys | sha256sum | cut -d' ' -f1; }

# A kill switch's pid and its session ("" for a game played at the desk);
# the one beside a picker is no game's.
stream_killswitches() {
  local p argv session
  for p in "${GOTG_PROC:-/proc}"/[0-9]*; do
    [[ -O "$p" && -r "$p/cmdline" ]] || continue
    argv="$(tr '\0' ' ' 2>/dev/null <"$p/cmdline")" || continue
    [[ "${argv%% *}" == */gotg-killswitch || "${argv%% *}" == gotg-killswitch ]] || continue
    [[ "$argv" != *" --overlay-only "* ]] || continue
    session="$(tr '\0' '\n' 2>/dev/null <"$p/environ" | sed -n 's/^GOTG_STREAM_SESSION=//p' | first_line || true)"
    printf '%s %s\n' "${p##*/}" "$session"
  done
}

stream_playing_locally() { stream_killswitches | awk 'NF == 1 { found = 1 } END { exit !found }'; }

# A lock covers every output, the headless one too: the stream would show it.
stream_locked() {
  local p comm
  for p in "${GOTG_PROC:-/proc}"/[0-9]*; do
    [[ -O "$p" ]] || continue
    comm="$(cat "$p/comm" 2>/dev/null)" || continue
    case "$comm" in
      swaylock | gtklock | waylock | hyprlock | kscreenlocker_g*) return 0 ;;
    esac
  done
  return 1
}

# The registry's `busy`: what this host is doing, "" when it could stream.
stream_busy() {
  local sessions game
  sessions="$(stream_live_sessions)"
  if [[ -n "$sessions" ]]; then
    game="$(jq -r '.game // empty' <<<"$sessions" | first_line)"
    printf '%s' "streaming ${game:-the picker}" | cut -c1-64
  elif stream_playing_locally; then
    printf 'playing locally'
  elif stream_locked; then
    printf 'locked'
  fi
}

# What a beat posts: stream.json, and for Sunshine the v2 fields.
stream_beat_body() {
  local file backend
  file="$(stream_file)"
  backend="$(jq -r '.backend // empty' "$file")"
  local addresses
  addresses="$(stream_offered_addresses)"
  if [[ "$backend" != sunshine ]]; then
    jq --argjson addresses "$addresses" '. + {addresses: $addresses}' "$file"
    return
  fi
  jq --argjson protocol "$STREAM_PROTOCOL" --argjson platforms "$(stream_platforms)" \
    --arg games_hash "$(stream_games_hash)" --arg busy "$(stream_busy)" --argjson addresses "$addresses" \
    '. + {addresses: $addresses, protocol: $protocol, platforms: $platforms, games_hash: $games_hash, busy: $busy}' "$file"
}

# PUT the installed list, when a beat's answer said the service's is stale.
stream_put_games() {
  local name="$1" http
  http="$(stream_owner_send PUT "/stream/hosts/$name/games" /dev/null \
    "$(stream_installed_keys | jq -Rnc '{games: [inputs]}')")"
  [[ "$http" == 200 ]] || warn "the GOTG service did not take this host's games (HTTP $http)"
}

# <id> <state> [reason]: how a claimed request is going.
stream_request_state() {
  local id="$1" state="$2" reason="${3:-}" http out error
  out="$(mktemp)"
  http="$(stream_owner_send POST "/stream/requests/$id" "$out" \
    "$(jq -nc --arg s "$state" --arg r "$reason" '{state: $s} + (if $r == "" then {} else {reason: $r} end)')")"
  error="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
  rm -f "$out"
  if [[ "$http" == 409 && "$error" =~ is\ (ended|refused)\ cannot ]]; then
    # The page's DELETE got there first.
    log "request $id was already ${BASH_REMATCH[1]}"
  elif [[ "$http" != 200 ]]; then
    warn "could not tell the service request $id is $state (HTTP $http)${error:+: $error}"
  fi
}

# The oldest live request for this host, now ours; fails when none waits.
stream_claim() {
  local name="$1" out http
  out="$(mktemp)"
  http="$(stream_owner_send POST /stream/requests/claim "$out" "$(jq -nc --arg h "$name" '{host: $h}')")"
  if [[ "$http" == 200 ]]; then
    cat "$out"
    rm -f "$out"
    return 0
  fi
  [[ "$http" == 404 ]] || warn "could not claim a request (HTTP $http): $(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
  rm -f "$out"
  return 1
}

# Why this host will not play <game> [variant] now, or nothing.
stream_game_refusal() {
  local game="$1" variant="$2" name="$3" platform id
  platform="${game%%/*}"
  id="${game#*/}"
  if [[ ! "$platform" =~ $GOTG_PLATFORM_RE || ! "$id" =~ $GOTG_ID_RE ]]; then
    echo "unknown game"
  elif [[ -n "$variant" && ! "$variant" =~ ^[a-z0-9][a-z0-9_-]*$ ]]; then
    echo "unknown variant"
  elif [[ -z "$(stream_headless)" ]]; then
    echo "$name has no display for a game (sway's headless output, or KWin's virtual one)"
  elif [[ ! -x "$(stream_gamescope)" ]]; then
    echo "$name has no gamescope; run: gotg stream host"
  elif stream_playing_locally; then
    echo "busy: playing locally"
  elif stream_locked; then
    echo "$name is locked"
  elif [[ ! -e "$(library_games_dir)/$platform.$id${variant:+.$variant}" ]]; then
    local built
    built="$(stream_built_variants "$platform.$id")"
    echo "${variant:+its $variant build is }not installed on $name${built:+; built there: $built}"
  elif stream_needs_first_run "$platform.$id${variant:+.$variant}"; then
    echo "needs a first run at $name: play it there once to extract its assets"
  fi
}

stream_claimed_file() { printf '%s' "$GOTG_STATE_DIR/stream-game-claimed.json"; }

# `prep --game`, before Sunshine launches "GOTG game": the request claimed and
# checked, or the launch refused with a sentence the bridge gives the browser.
stream_game_prepare() {
  local name request id game variant why
  name="$(jq -r .name "$(stream_file)")"
  rm -f "$(stream_claimed_file)"
  (stream_as_owner && service_have) ||
    stream_refuse "$name cannot stream a game: no GOTG service is configured for its owner"
  request="$(stream_claim "$name")" ||
    stream_refuse "$name has no game waiting: pick one on your device first"
  id="$(jq -r .id <<<"$request")"
  game="$(jq -r .game <<<"$request")"
  variant="$(stream_variant_of "$game" "$(jq -r '.variant // empty' <<<"$request")")"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || stream_refuse "the service gave a request id that is not one: $(printable "$id")"
  if [[ "$(jq -r '.install // false' <<<"$request")" == true ]]; then
    why="an install is not a game to stream"
  else
    why="$(stream_game_refusal "$game" "$variant" "$name")"
  fi
  if [[ -n "$why" ]]; then
    stream_request_state "$id" refused "$why"
    stream_refuse "$name will not play $(printable "$game"): $why"
  fi
  jq -c --argjson at "$(date +%s)" '. + {claimed_at: $at}' <<<"$request" >"$(stream_claimed_file)"
}

# What prep claimed, if it is this launch's; else claimed now (a prep from
# before this command, or none).
stream_game_request() {
  local name="$1" file at
  file="$(stream_claimed_file)"
  if [[ -f "$file" ]]; then
    at="$(jq -r '.claimed_at // 0' "$file" 2>/dev/null || echo 0)"
    if (($(date +%s) - at <= 60)); then
      jq -c 'del(.claimed_at)' "$file"
      rm -f "$file"
      return 0
    fi
    rm -f "$file"
  fi
  stream_claim "$name"
}

# The "GOTG game" app: play the claimed request in gamescope on the headless
# output, and end it with the stream (or the stream with it).
stream_game() {
  [[ $# -eq 0 ]] || die "usage: gotg stream game"
  stream_need_host
  # The registry and the request are the host owner's; the game itself plays
  # as this desk's own login, its saves too.
  (stream_as_owner && service_have) || die "no GOTG service is configured for this host's owner; run: gotg stream host"
  stream_find_display
  local name request id game variant version why log
  log="$(stream_game_log)"
  # One session at a time: the log is this session's, also for `status`.
  mkdir -p "$GOTG_STATE_DIR"
  : >"$log"
  # stderr through tee; at exit the tee is waited for, or the last words
  # (a die's) can reach neither the log nor the caller.
  exec {STREAM_GAME_ERR}>&2 2> >(tee -a "$log" >&"$STREAM_GAME_ERR")
  STREAM_GAME_TEE=$!
  trap 'exec 2>&"$STREAM_GAME_ERR"; wait "$STREAM_GAME_TEE" 2>/dev/null || true' EXIT
  name="$(jq -r .name "$(stream_file)")"
  request="$(stream_game_request "$name")" || die "no request waits for $name: pick a game on your device"
  id="$(jq -r .id <<<"$request")"
  game="$(jq -r .game <<<"$request")"
  variant="$(stream_variant_of "$game" "$(jq -r '.variant // empty' <<<"$request")")"
  version="$(jq -r '.version // empty' <<<"$request")"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || die "the service gave a request id that is not one: $(printable "$id")"
  if [[ "$(jq -r '.install // false' <<<"$request")" == true ]]; then
    stream_request_state "$id" refused "an install is not a game to stream"
    die "request $id asks for an install, which comes through the inbox, not $STREAM_GAME_APP"
  fi
  why="$(stream_game_refusal "$game" "$variant" "$name")"
  if [[ -n "$why" ]]; then
    stream_request_state "$id" refused "$why"
    die "refused $game: $why"
  fi
  stream_game_play "$id" "$game" "$variant" "$version"
}

# The "GOTG" app: the picker placed as a game is; bare on a host without the output.
stream_picker() {
  [[ $# -eq 0 ]] || die "usage: gotg stream picker"
  stream_need_host
  stream_find_display
  local session hl w h r
  session="$(stream_session)"
  hl="$(stream_headless)"
  if ! stream_can_place || [[ ! -x "$(stream_gamescope)" ]]; then
    exec "$session" --backend sunshine
  fi
  read -r w h r <<<"$(stream_client_mode)"
  log "the picker in gamescope on $hl at ${w}x${h}@${r}"
  stream_place "$BASHPID"
  # The desk's wayland socket would let a wayland-first window open on the desk.
  # Not setsid: Sunshine's Quit takes the app's group, picker and all.
  exec "$(stream_gamescope)" -W "$w" -H "$h" -r "$r" -f -- env -u WAYLAND_DISPLAY "$session" --backend sunshine
}

stream_game_play() {
  local id="$1" game="$2" variant="$3" version="$4" sid hl dir outer w h r child rc=0
  sid="g$id"
  hl="$(stream_headless)"
  outer="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  dir="$(stream_sessions_dir)/$sid"
  mkdir -p "$dir/runtime"
  chmod 700 "$dir" "$dir/runtime"
  read -r w h r <<<"$(stream_client_mode)"
  jq -n --arg id "$sid" --arg user "${USER:-$(id -un)}" --argjson pid "$$" --arg runtime "$dir/runtime" \
    --arg display "$hl" --argjson started "$(date +%s)" --arg game "$game" --arg request "$id" \
    '{id: $id, user: $user, backend: "sunshine", pid: $pid, runtime: $runtime, display: $display,
      started_at: $started, game: $game, request: $request}' >"$dir/session.json"

  local args=(play "$game")
  # "" is the plain build the refusal above found, not this desk's star.
  args+=("${variant:---plain}")
  [[ -z "$version" ]] || args+=(--version "$version")
  local inner scale=()
  inner="$(stream_game_inner "$w" "$h" "${game%%/*}")"
  [[ -z "$inner" ]] || scale=(-w "${inner% *}" -h "${inner#* }" -S fit)
  log "$sid: $game in gamescope on $hl at ${w}x${h}@${r}${inner:+, the game at ${inner/ /x}}"
  log "$sid: claimed for $( (stream_as_owner && stream_whoami)); the game and its saves sync as $(stream_whoami) (${GOTG_API_FILE:-$GOTG_CONFIG_DIR/api.json})"
  (
    # The session's own runtime dir keeps its danstick apart from one at the
    # desk; the desk's sockets are named absolutely first.
    [[ -z "${WAYLAND_DISPLAY:-}" || "$WAYLAND_DISPLAY" == /* ]] || export WAYLAND_DISPLAY="$outer/$WAYLAND_DISPLAY"
    [[ -n "${PULSE_SERVER:-}" || ! -S "$outer/pulse/native" ]] || export PULSE_SERVER="unix:$outer/pulse/native"
    [[ -n "${PIPEWIRE_REMOTE:-}" || ! -S "$outer/pipewire-0" ]] || export PIPEWIRE_REMOTE="$outer/pipewire-0"
    [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" || ! -S "$outer/bus" ]] || export DBUS_SESSION_BUS_ADDRESS="unix:path=$outer/bus"
    # The saves go up from here once gamescope is gone (stream_game_push), not
    # from a kill switch drawing in a compositor that is going away.
    export XDG_RUNTIME_DIR="$dir/runtime" GOTG_STREAM_SESSION="$sid" PULSE_SINK="$STREAM_SINK" GOTG_FULLSCREEN=1 \
      GOTG_KILLSWITCH_RELAY=1 \
      GOTG_KILLSWITCH_SAVES=0
    # Placed by pid as it maps, so the desk's focus never moves.
    stream_place "$BASHPID"
    # Its own session: Sunshine's SIGTERM to the app's group reaches only
    # this script, which ends the game by its kill switch so saves are pushed.
    exec "${GOTG_SETSID:-setsid}" "$(stream_gamescope)" -W "$w" -H "$h" ${scale[@]+"${scale[@]}"} -r "$r" -f -- \
      "$(stream_gotg)" "${args[@]}"
  ) </dev/null >>"$(stream_game_log)" 2>&1 &
  child=$!
  STREAM_GAME_CHILD=$child STREAM_GAME_ID=$sid STREAM_GAME_CLOSED=0
  trap stream_game_close TERM INT HUP
  stream_request_state "$id" playing
  (stream_post_once >/dev/null 2>&1 &)
  while kill -0 "$child" 2>/dev/null; do
    rc=0
    wait "$child" || rc=$?
  done
  trap - TERM INT HUP
  local why saves
  if ((STREAM_GAME_CLOSED)); then
    why="the stream was closed"
  elif ((rc == 0)); then
    why="the game exited"
  else
    why="the game stopped with status $rc"
  fi
  # Ignored from here: Sunshine's SIGTERM must not cut the push short.
  trap '' TERM INT HUP
  saves="$(stream_game_push "$sid" "$game" "$variant")"
  stream_request_state "$id" ended "$why; $saves"
  rm -rf "$dir"
  (stream_post_once >/dev/null 2>&1 &)
  log "$sid: ended"
}

# A closed stream: the menu's Exit (the game writes its saves in its grace),
# then undo's sweep of whatever still carries the session's id.
stream_game_close() {
  ((STREAM_GAME_CLOSED)) && return 0
  STREAM_GAME_CLOSED=1
  local ks argv="" watched="" own="" leaves t=0 tenths=$((STREAM_GAME_GRACE * 10))
  ks="$(stream_session_killswitch "$STREAM_GAME_ID" | first_line)"
  if [[ -n "$ks" ]]; then
    argv="$(tr '\0' ' ' 2>/dev/null <"${GOTG_PROC:-/proc}/$ks/cmdline")"
    watched="$(stream_killswitch_game "$ks")"
    # Read and placed before the Exit, which may take the kill switch and the game at once.
    own="$(stream_game_own_pid "$ks")"
    [[ -z "$own" ]] || stream_pid_under "$own" "$STREAM_GAME_CHILD" || own=""
  fi
  if [[ -n "$ks" ]] && kill -USR1 "$ks" 2>/dev/null; then
    log "$STREAM_GAME_ID: the stream closed; asked the kill switch (pid $ks) to exit the game (pid ${watched:-unknown})"
    [[ -n "$watched" ]] || log "$STREAM_GAME_ID: the kill switch's command line names no game: $(printable "${argv:0:200}")"
  else
    log "$STREAM_GAME_ID: the stream closed, and no kill switch of its own was found"
  fi
  if [[ -n "$watched" ]] && ! stream_pid_under "$watched" "$STREAM_GAME_CHILD"; then
    log "$STREAM_GAME_ID: pid $watched is not under this session's gamescope; asking all under it instead"
    watched=""
  fi
  # Under the launcher, the game is what is neither a shell nor its plumbing:
  # the emulator can have children (xdg-screensaver), and its launcher script too.
  local root="${own:-$watched}" game="" pids=()
  if [[ -n "$root" ]]; then
    [[ -n "$own" ]] && log "$STREAM_GAME_ID: the kill switch's game.pid is $(stream_proc_desc "$own:")"
    [[ -n "$own" ]] || log "$STREAM_GAME_ID: no game.pid from the kill switch; looking under pid $watched"
    game="$(stream_game_procs "$root")"
    leaves="$game"
  else
    leaves="$(stream_game_leaves "$STREAM_GAME_CHILD")"
  fi
  # The emulator is asked itself, so it quits while gamescope's display is up.
  if [[ -n "$leaves" ]]; then
    mapfile -t pids < <(cut -d: -f1 <<<"$leaves")
    leaves="$(stream_proc_desc "$leaves")"
    kill -TERM "${pids[@]}" 2>/dev/null || true
    log "$STREAM_GAME_ID: asked the game to quit: $leaves"
  fi
  while ((t < tenths)) && stream_game_running "$root"; do
    sleep 0.1
    t=$((t + 1))
  done
  local wait=3
  if stream_game_running "$root"; then
    log "$STREAM_GAME_ID: still running after ${STREAM_GAME_GRACE}s: $(stream_proc_desc "$(stream_game_procs "${root:-$STREAM_GAME_CHILD}")"); stopping gamescope (left: $(stream_game_leaves "$STREAM_GAME_CHILD" | tr '\n' ' ' | sed 's/ $//'))"
  else
    log "$STREAM_GAME_ID: the game exited $((t / 10)).$((t % 10)) s after being asked"
    # What is left (danstick, wrappers, tee, xdg-screensaver) is plumbing, not waited on.
    stream_wait_gone "$STREAM_GAME_CHILD" 5 && return 0
    wait=1
  fi
  # No longer live, so undo's sweep takes all that carries its id, gamescope first.
  rm -f "$(stream_sessions_dir)/$STREAM_GAME_ID/session.json"
  GOTG_STREAM_LEFTOVER_WAIT=$wait stream_end_leftovers "$STREAM_GAME_ID"
}

# Whether <pid> is <root> or below it.
stream_pid_under() {
  local pid="$1" root="$2" stat i
  for ((i = 0; i < 64; i++)); do
    [[ "$pid" == "$root" ]] && return 0
    [[ "$pid" =~ ^[0-9]+$ && "$pid" -gt 1 ]] || return 1
    stat="$(cat "/proc/$pid/stat" 2>/dev/null)" || return 1
    stat="${stat##*) }"
    pid="$(cut -d' ' -f2 <<<"$stat")"
  done
  return 1
}

# "pid:comm" per line: the innermost processes under <root>, or <root> with
# none; not gamescope's own (itself, Xwayland, its reaper) nor the watchers.
stream_game_leaves() {
  local root="$1" f rest pid ppid comm
  [[ "$root" =~ ^[0-9]+$ ]] || return 0
  for f in /proc/[0-9]*/stat; do
    rest="$(cat "$f" 2>/dev/null)" || continue
    pid="${rest%% *}"
    comm="${rest#*(}"
    comm="${comm%)*}"
    rest="${rest##*) }"
    ppid="$(cut -d' ' -f2 <<<"$rest")"
    printf '%s %s %s\n' "$pid" "$ppid" "${comm// /_}"
  done | awk -v root="$root" '
    { parent[$1] = $2; name[$1] = $3 }
    END {
      under[root] = 1
      do {
        grew = 0
        for (p in parent) if (!(p in under) && (parent[p] in under)) { under[p] = 1; grew = 1 }
      } while (grew)
      for (p in under) if (p != root) has[parent[p]] = 1
      for (p in under) {
        if (p in has) continue
        if (name[p] ~ /^(Xwayland|gamescope|gamescopereaper|gotg-killswitch)$/) continue
        print p ":" name[p]
      }
    }' | sort -n | while IFS=: read -r pid comm; do
    # The saves and log watchers finish on their own, as undo's sweep lets them.
    case " $(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline")" in
      *" saves watch "* | *" saves push "* | *" logs watch "*) continue ;;
    esac
    printf '%s:%s\n' "$pid" "$comm"
  done
}

# What a launch runs beside the game, by comm, and the interpreters its
# scripts run as, by exe: never the game itself.
STREAM_PLUMBING_RE='[.]?danstick.*|gotg.*|tee|head|cat|xdg-screensaver|xprop|xset|sleep|Xwayland|gamescope.*'
STREAM_SHELL_RE='bash|sh|dash|zsh|env|setsid|timeout|nice'

# <root>: the game is running under it, else (no root) while gamescope is.
stream_game_running() {
  if [[ -n "$1" ]]; then
    [[ -n "$(stream_game_procs "$1")" ]]
  else
    kill -0 "$STREAM_GAME_CHILD" 2>/dev/null
  fi
}

# "pid:comm" per process of the game at or under <root>.
stream_game_procs() {
  local root="$1" f rest pid ppid comm exe
  [[ "$root" =~ ^[0-9]+$ ]] || return 0
  for f in /proc/[0-9]*/stat; do
    rest="$(cat "$f" 2>/dev/null)" || continue
    pid="${rest%% *}"
    comm="${rest#*(}"
    comm="${comm%)*}"
    rest="${rest##*) }"
    ppid="$(cut -d' ' -f2 <<<"$rest")"
    printf '%s %s %s\n' "$pid" "$ppid" "${comm// /_}"
  done | awk -v root="$root" '
    { parent[$1] = $2; name[$1] = $3 }
    END {
      if (!(root in name)) exit
      under[root] = 1
      do {
        grew = 0
        for (p in parent) if (!(p in under) && (parent[p] in under)) { under[p] = 1; grew = 1 }
      } while (grew)
      for (p in under) print p ":" name[p]
    }' | sort -n | while IFS=: read -r pid comm; do
    [[ ! "$comm" =~ ^($STREAM_PLUMBING_RE)$ ]] || continue
    exe="$(readlink "/proc/$pid/exe" 2>/dev/null)" || exe=""
    exe="${exe##*/}"
    [[ ! "${exe% (deleted)}" =~ ^($STREAM_SHELL_RE)$ ]] || continue
    case " $(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline")" in
      *" saves watch "* | *" saves push "* | *" logs watch "*) continue ;;
    esac
    printf '%s:%s\n' "$pid" "$comm"
  done
}

# "pid:comm" lines as "pid comm (its command line)", for the log.
stream_proc_desc() {
  local pid comm args out=()
  while IFS=: read -r pid comm; do
    [[ -n "$pid" ]] || continue
    [[ -n "$comm" ]] || comm="$(cat "/proc/$pid/comm" 2>/dev/null || echo gone)"
    args="$(tr '\0' ' ' 2>/dev/null <"/proc/$pid/cmdline" | cut -c1-160 | sed 's/ $//')"
    out+=("$pid $comm${args:+ ($(printable "$args"))}")
  done <<<"$1"
  local IFS=';'
  printf '%s' "${out[*]:-none}" | sed 's/;/; /g'
}

# The game's own pid, as gotg-play wrote it for the overlay beside it.
stream_game_own_pid() {
  local ks="$1" dir pid
  [[ "$ks" =~ ^[0-9]+$ ]] || return 0
  dir="$(tr '\0' '\n' 2>/dev/null <"${GOTG_PROC:-/proc}/$ks/environ" | sed -n 's/^GOTG_SESSION_DIR=//p' | first_line || true)"
  [[ "$dir" == /* && -f "$dir/game.pid" ]] || return 0
  pid="$(head -c 16 "$dir/game.pid" | first_line)"
  [[ ! "$pid" =~ ^[0-9]+$ ]] || printf '%s' "$pid"
}

# The pid a kill switch watches: its --pid.
stream_killswitch_game() {
  tr '\0' '\n' 2>/dev/null <"${GOTG_PROC:-/proc}/$1/cmdline" | sed -n '/^--pid$/{n;p;q}' | grep -E '^[0-9]+$' || true
}

# <sid> <game> [variant]: this desk's saves of the game sent up, as its own
# login; what happened, in a few words for the request and the log.
stream_game_push() {
  local sid="$1" game="$2" variant="$3" out rc=0 said
  out="$(mktemp)"
  timeout "$STREAM_GAME_PUSH_SECONDS" "$(stream_gotg)" saves push "$game" ${variant:+"$variant"} \
    </dev/null >"$out" 2>&1 || rc=$?
  sed 's/^/  push: /' "$out" >>"$(stream_game_log)" 2>/dev/null || true
  said="$(printable "$(grep -v '^[[:space:]]*$' "$out" | tail -n 1 | sed 's/\x1b\[[0-9;]*m//g')" | cut -c1-120)"
  rm -f "$out"
  case "$rc" in
    0) said="saves pushed as $(stream_whoami)" ;;
    124) said="the saves push took over ${STREAM_GAME_PUSH_SECONDS}s and was stopped" ;;
    *) said="saves not pushed: ${said:-status $rc}" ;;
  esac
  log "$sid: $said"
  printf '%s' "$said"
}

# One look at the inbox, waiting up to <seconds>: PINs are paired, installs
# started (stream-install.sh). Fails when the service did not answer.
stream_inbox_once() {
  local wait="${1:-0}" name out http item pin client
  name="$(jq -r .name "$(stream_file)")"
  out="$(mktemp)"
  http="$(stream_as_owner && service_curl -sS --max-time "$((wait + 15))" -o "$out" -w '%{http_code}' \
    "$(service_url)/stream/hosts/$name/inbox?wait=$wait")" || http=000
  if [[ "$http" != 200 ]]; then
    rm -f "$out"
    return 1
  fi
  while IFS= read -r item; do
    pin="$(jq -r .pin <<<"$item")"
    client="$(printable "$(jq -r '.client // ""' <<<"$item")")"
    [[ "$pin" =~ ^[0-9]{4}$ ]] || continue
    stream_inbox_pair "$pin" "$client"
  done < <(jq -c '.pair[]?' "$out")
  while IFS= read -r item; do
    stream_install_take "$item"
  done < <(jq -c '.install[]?' "$out")
  rm -f "$out"
}

# The client posts its PIN, then asks Sunshine: the PIN can be here first.
stream_inbox_pair() {
  local pin="$1" client="$2" try tries="${GOTG_STREAM_PAIR_TRIES:-15}"
  for ((try = 0; try < tries; try++)); do
    if (stream_pair "$pin") 2>/dev/null || { [[ -n "$client" ]] && (stream_pair "$pin" --client "$client") 2>/dev/null; }; then
      success "${client:-a client} is paired with this host, by a PIN sent through the service"
      return 0
    fi
    sleep "${GOTG_STREAM_PAIR_EVERY:-2}"
  done
  warn "a PIN from ${client:-a client} came through the service, but no Moonlight was waiting for it"
}

stream_inbox() {
  local wait=0
  case "${1:-}" in
    --wait)
      [[ "${2:-}" =~ ^[0-9]+$ && "$2" -le 25 ]] || die "usage: gotg stream inbox [--wait <0-25>]"
      wait="$2"
      ;;
    "") ;;
    *) die "usage: gotg stream inbox [--wait <0-25>]" ;;
  esac
  stream_need_host
  stream_need_service
  stream_inbox_once "$wait" || die "could not read this host's inbox from $(service_url)"
}

# Between two beats: the inbox, long-polled, for a Sunshine host.
stream_beat_wait() {
  local seconds="$1" until now left
  until=$(($(date +%s) + seconds))
  if [[ "$(jq -r '.backend // empty' "$(stream_file)")" != sunshine ]]; then
    sleep "$seconds"
    return
  fi
  while now="$(date +%s)" && ((now < until)); do
    left=$((until - now))
    ((left <= 25)) || left=25
    stream_inbox_once "$left" 2>/dev/null || sleep "$((left < 10 ? left : 10))"
  done
}

# A request for a game on a host, as a picker will make it: then Moonlight's
# "GOTG game" on that host plays it.
stream_request() {
  local host="" game="" variant="" version="" install=false follow=0
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --version)
        [[ $# -ge 2 ]] || die "--version needs a value"
        version="$2"
        shift 2
        ;;
      --install)
        install=true
        shift
        ;;
      --follow)
        follow=1
        shift
        ;;
      --state)
        [[ $# -eq 2 ]] || die "usage: gotg stream request --state <id>"
        stream_request_read "$2"
        return
        ;;
      -*) die "unknown option: $1 (see gotg stream help)" ;;
      *)
        if [[ -z "$host" ]]; then
          host="$1"
        elif [[ -z "$game" ]]; then
          game="$1"
        elif [[ -z "$variant" ]]; then
          variant="$1"
        else
          die "usage: gotg stream request <host> <platform>/<id> [variant] [--version v] [--install] [--follow]"
        fi
        shift
        ;;
    esac
  done
  [[ -n "$host" && "$game" == */* ]] ||
    die "usage: gotg stream request <host> <platform>/<id> [variant] [--version v] [--install] [--follow]"
  # The file's name, which an older host also knows.
  variant="$(stream_variant_of "$game" "$variant")"
  stream_need_service
  local out http id where
  out="$(mktemp)"
  http="$(stream_service_send POST /stream/requests "$out" "$(jq -nc --arg h "$host" --arg g "$game" \
    --arg v "$variant" --arg ver "$version" --arg c "$(stream_default_name)" --argjson i "$install" \
    '{host: $h, game: $g, client: $c} + (if $v == "" then {} else {variant: $v} end)
      + (if $ver == "" then {} else {version: $ver} end) + (if $i then {install: true} else {} end)')")"
  if [[ "$http" == 000 ]]; then
    rm -f "$out"
    die "could not reach the GOTG service at $(service_url)"
  fi
  if [[ "$http" != 200 ]]; then
    local error
    error="$(printable "$(jq -r '.error // empty' "$out" 2>/dev/null)")"
    rm -f "$out"
    die "the GOTG service refused the request (HTTP $http): $error"
  fi
  id="$(jq -r .id "$out")"
  rm -f "$out"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || die "the service gave a request id that is not one: $(printable "$id")"
  printf '%s\n' "$id"
  if [[ "$install" == true ]]; then
    log "asked $host to install $game"
    ((follow)) || return 0
    stream_request_follow "$id"
    return
  fi
  out="$(mktemp)"
  where=""
  if stream_fetch_hosts "$out" 2>/dev/null; then
    where="$(jq -r --arg n "$host" '.hosts[] | select(.name == $n) | "\(.address):\(.port)"' "$out" | first_line)"
  fi
  rm -f "$out"
  log "requested $game on $host; within 60 s, start \"$STREAM_GAME_APP\" from Moonlight:"
  log "  moonlight stream ${where:-<$host>} \"$STREAM_GAME_APP\""
  ((follow)) || return 0
  stream_request_follow "$id"
}

# One read of a request, its record as JSON on stdout: what the picker polls
# while a host installs for it.
stream_request_read() {
  local id="$1" out http
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || die "not a request id: $(printable "$id")"
  stream_need_service
  out="$(mktemp)"
  http="$(service_curl -sS --max-time 20 -o "$out" -w '%{http_code}' "$(service_url)/stream/requests/$id")" || http=000
  if [[ "$http" == 200 ]] && jq -c . "$out" 2>/dev/null; then
    rm -f "$out"
    return 0
  fi
  rm -f "$out"
  [[ "$http" != 000 ]] || die "could not reach the GOTG service at $(service_url)"
  die "the GOTG service did not give request $id (HTTP $http)"
}

# Print a request's state as it changes, until it ends: 0 ended, 1 refused.
stream_request_follow() {
  local id="$1" record state reason seen=""
  while :; do
    record="$(service_curl -sS --max-time 20 "$(service_url)/stream/requests/$id" 2>/dev/null || true)"
    state="$(jq -r '.state // empty' <<<"$record" 2>/dev/null || true)"
    reason="$(printable "$(jq -r '.reason // empty' <<<"$record" 2>/dev/null || true)")"
    if [[ -n "$state" && "$state $reason" != "$seen" ]]; then
      seen="$state $reason"
      log "$state${reason:+: $reason}"
    fi
    case "$state" in
      ended) return 0 ;;
      refused) return 1 ;;
    esac
    sleep "${GOTG_STREAM_FOLLOW_EVERY:-2}"
  done
}

# `stop`: the sink unloaded.
stream_sink_unload() {
  local pactl module
  rm -f "$(stream_sink_before_file)"
  pactl="$(stream_pactl)"
  [[ -n "$pactl" ]] || return 0
  module="$("$pactl" list short modules 2>/dev/null |
    awk -v s="sink_name=$STREAM_SINK" '$2 == "module-null-sink" && index($0, s) { print $1; exit }')"
  [[ -z "$module" ]] || "$pactl" unload-module "$module" >/dev/null 2>&1 || true
}
