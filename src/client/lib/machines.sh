# shellcheck shell=bash
# This machine's half of docs/machine-updates.md: say what GOTG it runs, act on
# an update another of the user's machines asked for, and ask one of them.

machines_state_file() { printf '%s' "$GOTG_STATE_DIR/machines.json"; }
machines_update_log() { printf '%s' "$GOTG_STATE_DIR/machines-update.log"; }
machines_playing_lock() { printf '%s' "$GOTG_STATE_DIR/locks/playing.lock"; }
machines_flock() { "${GOTG_FLOCK:-flock}" "$@"; }
machines_gotg() { printf '%s' "${GOTG_MACHINES_GOTG:-$(stream_gotg)}"; }
# Unseen for three timer periods: asleep or off.
MACHINES_ASLEEP_AFTER=900

# Taken just before the exec into the game, shared, so the emulator inherits
# it and any game alive keeps an update from running under it.
machines_hold_playing() {
  local lock
  lock="$(machines_playing_lock)"
  mkdir -p "$(dirname "$lock")" 2>/dev/null || return 0
  exec {MACHINES_PLAYING_FD}>"$lock" 2>/dev/null || return 0
  machines_flock -s -n "$MACHINES_PLAYING_FD" 2>/dev/null || true
}

# game, stream, or nothing.
machines_busy() {
  local lock
  lock="$(machines_playing_lock)"
  if [[ -e "$lock" ]] && ! machines_flock -x -n "$lock" true 2>/dev/null; then
    printf game
  elif [[ -f "$(stream_file)" && -n "$(stream_live_sessions)" ]]; then
    printf stream
  fi
}

machines_rev() {
  local library rev=""
  library="$(gotg_library)"
  [[ -z "$library" ]] || rev="$(updates_gotg_locked "$library")"
  [[ "$rev" =~ ^[0-9a-f]{40}$ ]] && printf '%s' "$rev"
  return 0
}

# Whether the client and picker roots are what the library as locked builds.
machines_current() {
  local available
  available="$(updates_json 2>/dev/null | jq -r '.gotg.available' 2>/dev/null)" || available=""
  [[ "$available" == false ]] && printf true || printf false
}

# <out file> <method> <path> [<json body>]: prints the HTTP status.
machines_api() {
  local out="$1" method="$2" path="$3" body="${4:-}" http
  local -a data=()
  [[ -z "$body" ]] || data=(-H 'Content-Type: application/json' --data-binary "$body")
  http="$(service_curl -sS --max-time 20 -o "$out" -w '%{http_code}' -X "$method" \
    ${data[@]+"${data[@]}"} "$(service_url)/machines$path" 2>/dev/null)" || http=000
  printf '%s' "$http"
}

machines_error() { printable "$(jq -r '.error // empty' "$1" 2>/dev/null)"; }

# POST /machines/me; the answer, which says whether an update was asked, is kept.
# A cluster host names itself (its token is not one device's); nobody else may.
machines_report() {
  local name="${1:-}" out http body
  body="$(jq -nc --arg rev "$(machines_rev)" --argjson current "$(machines_current)" \
    --arg busy "$(machines_busy)" --arg name "$name" \
    '{rev: $rev, current: $current, busy: $busy} + (if $name == "" then {} else {name: $name} end)')"
  out="$(mktemp)"
  http="$(machines_api "$out" POST /me "$body")"
  if [[ "$http" != 200 ]]; then
    warn "the GOTG service did not take this machine's report (HTTP $http): $(machines_error "$out")"
    rm -f "$out"
    return 1
  fi
  mkdir -p "$(dirname "$(machines_state_file)")"
  mv -f "$out" "$(machines_state_file)"
}

# <state> [<reason>] [<rev>]
machines_outcome() {
  local out http body
  body="$(jq -nc --arg state "$1" --arg reason "${2:-}" --arg rev "${3:-}" '{state: $state, reason: $reason, rev: $rev}')"
  out="$(mktemp)"
  http="$(machines_api "$out" POST /me/outcome "$body")"
  [[ "$http" == 200 ]] || warn "the GOTG service did not take what happened (HTTP $http): $(machines_error "$out")"
  rm -f "$out"
}

# Report, then do what was asked if this machine is free to.
machines_sync() {
  service_have || {
    log "no GOTG service is configured; run: gotg login"
    return 0
  }
  machines_report || return 1
  local state busy reason
  state="$(machines_state_file)"
  [[ "$(jq -r '.wanted and (.managed | not)' "$state")" == true ]] || return 0
  busy="$(machines_busy)"
  case "$busy" in
    game) reason="in a game" ;;
    stream) reason="hosting a stream" ;;
    *) reason="" ;;
  esac
  if [[ -n "$reason" ]]; then
    log "an update was asked of this machine by $(printable "$(jq -r .wanted_by "$state")"); waiting: $reason"
    # Said once per reason, not on every tick.
    [[ "$(jq -r '.outcome.reason // ""' "$state")" == "$reason" ]] || machines_outcome waiting "$reason"
    return 0
  fi
  log "updating, as $(printable "$(jq -r .wanted_by "$state")") asked"
  machines_outcome updating
  if "$(machines_gotg)" update self >"$(machines_update_log)" 2>&1; then
    machines_report >/dev/null || true
    machines_outcome updated "" "$(machines_rev)"
    log "updated to $(machines_rev | cut -c1-7)"
  else
    reason="$(grep -v '^picker' "$(machines_update_log)" | tail -n1 | sed 's/^error: //')"
    reason="$(printable "$reason" | cut -c1-200)"
    machines_outcome failed "${reason:-gotg update self failed}"
    warn "the update failed: ${reason:-see $(machines_update_log)}"
    return 1
  fi
}

# GET /machines into <out>, with this machine's own revision beside it.
machines_fetch() {
  local out="$1" raw http
  raw="$(mktemp)"
  http="$(machines_api "$raw" GET "")"
  if [[ "$http" != 200 ]]; then
    warn "could not list your machines (HTTP $http): $(machines_error "$raw")"
    rm -f "$raw"
    return 1
  fi
  jq --arg here "$(machines_rev)" --argjson asleep "$MACHINES_ASLEEP_AFTER" \
    '.here = $here | .asleep_after = $asleep' "$raw" >"$out"
  rm -f "$raw"
}

# One line a person reads about a machine, from GET /machines's record.
# shellcheck disable=SC2016 # a jq program
MACHINES_STATUS_JQ='
  def short: if . == null or . == "" then "?" else .[0:7] end;
  def ago: ($now - .last_seen) as $s
    | if $s < 3600 then "\($s / 60 | floor) min" elif $s < 172800 then "\($s / 3600 | floor) h"
      else "\($s / 86400 | floor) days" end;
  def asleep: ($now - .last_seen) >= $asleep;
  if .managed then "moves with its image"
  elif .outcome.state == "updated" then "updated to \(.outcome.rev | short)"
  elif .outcome.state == "failed" then "failed: \(.outcome.reason)"
  elif .outcome.state == "waiting" then "waiting: \(.outcome.reason)"
  elif .outcome.state == "updating" then "updating"
  elif .wanted and asleep then "asked; waiting: asleep, last seen \(ago) ago"
  elif .wanted then "asked"
  elif .rev == $here then "current"
  elif .rev == "" then "no library pin"
  else "behind" end'

machines_list() {
  local json=0 out
  [[ "${1:-}" != --json ]] || json=1
  service_have || die "no GOTG service is configured; run: gotg login"
  out="$(mktemp)"
  machines_fetch "$out" || {
    rm -f "$out"
    return 1
  }
  if ((json)); then
    jq -c --arg others "$(machines_update_others)" "(.now) as \$now | (.here) as \$here | (.asleep_after) as \$asleep
      | .update_others = \$others | .machines |= map(. + {status: ($MACHINES_STATUS_JQ)})" "$out"
  elif [[ "$(jq '.machines | length' "$out")" == 0 ]]; then
    log "no machine of yours has reported yet; on each one run: gotg machines enable"
  else
    jq -r "(.now) as \$now | (.here) as \$here | (.asleep_after) as \$asleep | .machines[]
      | [(.name + (if .self then \" (this one)\" else \"\" end)),
         (if .rev == \"\" then \"-\" else .rev[0:7] end), ($MACHINES_STATUS_JQ)] | @tsv" "$out" |
      _machines_columns
  fi
  rm -f "$out"
}

# name, rev and words on tab-separated lines, as aligned columns.
_machines_columns() {
  local -a names=() revs=() words=()
  local name rev status width=0 i
  while IFS=$'\t' read -r name rev status; do
    name="$(printable "$name")"
    names+=("$name") revs+=("$rev") words+=("$(printable "$status")")
    ((${#name} <= width)) || width=${#name}
  done
  for i in "${!names[@]}"; do
    printf '%-*s  %-7s  %s\n' "$width" "${names[i]}" "${revs[i]}" "${words[i]}"
  done
}

machines_ask() {
  local name="${1:-}" out http
  [[ "$name" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]] || die "usage: gotg machines ask <machine>"
  service_have || die "no GOTG service is configured; run: gotg login"
  out="$(mktemp)"
  http="$(machines_api "$out" POST "/$name/update")"
  if [[ "$http" != 200 ]]; then
    local error
    error="$(machines_error "$out")"
    rm -f "$out"
    die "could not ask $name (HTTP $http): $error"
  fi
  rm -f "$out"
  log "asked $name to update; it will when it is next on and free (gotg machines shows how it went)"
}

# The user's other machines a just-finished update could be offered to:
# not this one, not the cluster's, with a pin, and not on this one's revision.
machines_behind() {
  local out
  out="$(mktemp)"
  machines_fetch "$out" || {
    rm -f "$out"
    return 1
  }
  jq -r '.here as $here | .machines[] | select((.self | not) and (.managed | not) and .rev != "" and .rev != $here) | .name' "$out"
  rm -f "$out"
}

# ask (the default), always or never: `update_others` in the config.
machines_update_others() {
  local setting=""
  ! config_exists || setting="$(config_get update_others 2>/dev/null || true)"
  case "$setting" in
    always | never) printf '%s' "$setting" ;;
    *) printf ask ;;
  esac
}

# After `gotg update` here: "Update <machine> too?" for each one behind. `all`
# (or update_others: always) asks every one without a question; never asks none.
machines_offer() {
  local mode="${1:-ask}" setting name answer
  local -a behind=()
  service_have || return 0
  setting="$(machines_update_others)"
  [[ "$setting" != always ]] || mode=all
  [[ "$mode" == all || "$setting" != never ]] || return 0
  [[ "$mode" == all ]] || is_tty || return 0
  machines_report >/dev/null 2>&1 || return 0
  mapfile -t behind < <(machines_behind 2>/dev/null)
  ((${#behind[@]} > 0)) || return 0
  for name in "${behind[@]}"; do
    [[ "$name" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]] || continue
    if [[ "$mode" != all ]]; then
      read -r -p "Update $name too? [y/N] " answer </dev/tty || answer=""
      [[ "$answer" == [yY]* ]] || continue
    fi
    (machines_ask "$name") || true
  done
}

machines_units_dir() { stream_units_dir; }

# A user timer: every few minutes, and soon after a start or a wake.
machines_enable() {
  local dir gotg
  service_have || die "no GOTG service is configured; run: gotg login"
  dir="$(machines_units_dir)"
  gotg="$(stream_gotg)"
  mkdir -p "$dir"
  cat >"$dir/gotg-machines.service" <<EOF
[Unit]
Description=GOTG: report this machine, and update it when another of yours asked

[Service]
Type=oneshot
Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR
Environment=GOTG_STATE_DIR=$GOTG_STATE_DIR
ExecStart=$gotg machines sync
Nice=10
EOF
  cat >"$dir/gotg-machines.timer" <<EOF
[Unit]
Description=GOTG: report this machine every few minutes

[Timer]
OnStartupSec=1min
OnUnitActiveSec=${GOTG_MACHINES_INTERVAL:-5min}

[Install]
WantedBy=timers.target
EOF
  stream_systemctl daemon-reload
  stream_systemctl enable --now gotg-machines.timer
  machines_report || true
  log "this machine reports to the GOTG service now, and updates when another of yours asks"
}

machines_disable() {
  stream_systemctl disable --now gotg-machines.timer 2>/dev/null || true
  rm -f "$(machines_units_dir)/gotg-machines.service" "$(machines_units_dir)/gotg-machines.timer"
  stream_systemctl daemon-reload 2>/dev/null || true
  log "this machine no longer reports; other machines still list it until: gotg machines forget <name>"
}

machines_forget() {
  local name="${1:-}" out http
  [[ "$name" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]] || die "usage: gotg machines forget <machine>"
  out="$(mktemp)"
  http="$(machines_api "$out" DELETE "/$name")"
  [[ "$http" == 200 ]] || die "could not forget $name (HTTP $http): $(machines_error "$out")"
  rm -f "$out"
  log "forgot $name"
}

machines_usage() {
  cat <<'EOF'
usage: gotg machines [--json]           your machines: the GOTG each runs, and how an asked update went
       gotg machines ask <machine>      ask it to update; it does when it is next on, idle, and not hosting
       gotg machines sync               report this machine, then do an update asked of it
       gotg machines enable | disable   report every 5 minutes from a systemd user timer, or stop
       gotg machines forget <machine>   take it off the list
EOF
}

cmd_machines() {
  local sub="${1:-}"
  [[ $# -eq 0 ]] || shift
  case "$sub" in
    "" | --json) machines_list "$sub" ;;
    ask) machines_ask "$@" ;;
    sync) machines_sync ;;
    enable) machines_enable ;;
    disable) machines_disable ;;
    forget) machines_forget "$@" ;;
    help | -h | --help) machines_usage ;;
    *)
      machines_usage >&2
      exit 1
      ;;
  esac
}
