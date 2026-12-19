# One streamed GOTG session: the picker on the display a streaming backend
# (Sunshine, Wolf) made, with a danstick and credentials of its own.
# Interface and why: docs/streaming-plan.md, "The session launcher".

usage() {
  cat <<'EOF'
usage: gotg-stream-session [--id <id>] [--backend sunshine|wolf]
       gotg-stream-session --print sunshine|wolf
       gotg-stream-session --list
       gotg-stream-session --sweep

Starts the picker on the backend's display. Each session gets its own
XDG_RUNTIME_DIR, so its own danstick daemon and socket.

  --id <id>          names the session (default: s<pid>)
  --backend <name>   recorded in session.json (default: from the environment)
  --print <backend>  the app entry to give that backend, on stdout
  --list             live sessions under GOTG_STREAM_DIR, as JSON lines
  --sweep            remove the directories of sessions that have ended

Environment:
  WAYLAND_DISPLAY / DISPLAY    the backend's display; one is required
  GOTG_STREAM_TOKEN, GOTG_SERVICE_URL
                               a cluster session's credentials, written to a
                               session api.json; unset, the user's own are used
  GOTG_STREAM_USER             whose session (default: $USER)
  GOTG_STREAM_DIR              where sessions live (default: $XDG_RUNTIME_DIR/gotg-stream)
  GOTG_STREAM_WAIT             seconds to wait for the display socket (default: 30)
  GOTG_PICKER                  the picker to run (default: gotg-ui)
EOF
}

log() { printf 'gotg-stream-session: %s\n' "$*" >&2; }

die() {
  printf 'gotg-stream-session: %s\n' "$*" >&2
  exit 1
}

outer_runtime="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
stream_dir="${GOTG_STREAM_DIR:-$outer_runtime/gotg-stream}"

self() { readlink -f "${BASH_SOURCE[0]}"; }

print_entry() {
  local cmd
  cmd="$(self)"
  case "$1" in
    sunshine)
      jq -n --arg cmd "$cmd" \
        '{name: "GOTG", cmd: ($cmd + " --backend sunshine"), "auto-detach": "true", "wait-all": "true"}'
      ;;
    wolf)
      printf '[[profiles.apps]]\ntitle = "GOTG"\n\n[profiles.apps.runner]\ntype = "process"\nrun_cmd = "%s --backend wolf"\n' "$cmd"
      ;;
    *) die "--print takes sunshine or wolf" ;;
  esac
}

# A session is live while the pid in its session.json is.
list_sessions() {
  local f
  for f in "$stream_dir"/*/session.json; do
    [[ -f "$f" ]] || continue
    if kill -0 "$(jq -r .pid "$f")" 2>/dev/null; then
      jq -c . "$f"
    fi
  done
}

sweep_dead() {
  local f
  for f in "$stream_dir"/*/session.json; do
    [[ -f "$f" ]] || continue
    kill -0 "$(jq -r .pid "$f")" 2>/dev/null && continue
    # A mount a dead session left (a document portal's FUSE) is not this session's to fail on.
    rm -rf "$(dirname "$f")" 2>/dev/null || log "could not clear $(dirname "$f"); leaving it"
  done
}

guess_backend() {
  if [[ -n "${SUNSHINE_APP_ID:-}" ]]; then
    echo sunshine
  else
    echo unknown
  fi
}

# The backend's sockets are named relative to its runtime dir; the session
# is about to get another one, so name them absolutely first.
pin_outer_sockets() {
  if [[ -n "${WAYLAND_DISPLAY:-}" && "$WAYLAND_DISPLAY" != /* ]]; then
    export WAYLAND_DISPLAY="$outer_runtime/$WAYLAND_DISPLAY"
  fi
  if [[ -z "${PULSE_SERVER:-}" && -S "$outer_runtime/pulse/native" ]]; then
    export PULSE_SERVER="unix:$outer_runtime/pulse/native"
  fi
  if [[ -z "${PIPEWIRE_REMOTE:-}" && -S "$outer_runtime/pipewire-0" ]]; then
    export PIPEWIRE_REMOTE="$outer_runtime/pipewire-0"
  fi
  if [[ -z "${DBUS_SESSION_BUS_ADDRESS:-}" && -S "$outer_runtime/bus" ]]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$outer_runtime/bus"
  fi
}

# Wolf starts the app before its compositor's socket exists.
wait_for_display() {
  local wait="${GOTG_STREAM_WAIT:-30}" i
  [[ -n "${WAYLAND_DISPLAY:-}" ]] || return 0
  for ((i = 0; i < wait * 10; i++)); do
    [[ -S "$WAYLAND_DISPLAY" ]] && return 0
    sleep 0.1
  done
  die "no display socket at $WAYLAND_DISPLAY after ${wait}s"
}

start() {
  local id="" backend=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --id) id="${2:?--id needs a value}"; shift 2 ;;
      --backend) backend="${2:?--backend needs a value}"; shift 2 ;;
      *) die "unknown option: $1 (--help)" ;;
    esac
  done
  [[ -n "$id" ]] || id="s$$"
  [[ "$id" =~ ^[A-Za-z0-9_-]{1,64}$ ]] || die "not a usable session id: $id"
  [[ -n "$backend" ]] || backend="$(guess_backend)"
  [[ -n "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]] ||
    die "no WAYLAND_DISPLAY or DISPLAY: run this from a streaming backend"

  local picker="${GOTG_PICKER:-gotg-ui}"
  command -v "$picker" >/dev/null || die "no picker: $picker"

  pin_outer_sockets
  wait_for_display

  mkdir -p "$stream_dir"
  sweep_dead
  local session="$stream_dir/$id"
  if [[ -f "$session/session.json" ]]; then
    die "session $id is already running (pid $(jq -r .pid "$session/session.json"))"
  fi
  mkdir -p "$session/runtime"
  chmod 700 "$session" "$session/runtime"

  local user="${GOTG_STREAM_USER:-${USER:-$(id -un)}}"
  if [[ -n "${GOTG_STREAM_TOKEN:-}" ]]; then
    [[ -n "${GOTG_SERVICE_URL:-}" ]] || die "GOTG_STREAM_TOKEN needs GOTG_SERVICE_URL"
    mkdir -p "$session/config"
    (umask 077 && jq -n --arg url "$GOTG_SERVICE_URL" --arg token "$GOTG_STREAM_TOKEN" \
      '{url: $url, token: $token}' >"$session/config/api.json")
    export GOTG_CONFIG_DIR="$session/config"
  fi
  # Inherited by nothing past here: the picker reads the file.
  unset GOTG_STREAM_TOKEN

  jq -n --arg id "$id" --arg user "$user" --arg backend "$backend" \
    --argjson pid "$$" --arg runtime "$session/runtime" \
    --arg display "${WAYLAND_DISPLAY:-${DISPLAY:-}}" \
    --argjson started "$(date +%s)" \
    '{id: $id, user: $user, backend: $backend, pid: $pid, runtime: $runtime,
      display: $display, started_at: $started}' >"$session/session.json"

  export XDG_RUNTIME_DIR="$session/runtime"
  export GOTG_STREAM_SESSION="$id"
  export GOTG_UI_FULLSCREEN=1
  # With no udevd (a pod) SDL's udev discovery never hears of a pad made after
  # start, which is every danstick clone: a seated pad that drove nothing.
  [[ -e "${GOTG_UDEV_CONTROL:-/run/udev/control}" ]] || export SDL_JOYSTICK_DISABLE_UDEV=1
  # exec keeps the pid in session.json the picker's, and so the game's.
  exec "$picker"
}

case "${1:-}" in
  -h | --help) usage ;;
  --print) print_entry "${2:-}" ;;
  --list) list_sessions ;;
  # The picker is exec'd, so nothing of the session outlives it to clean up;
  # the backend runs this when the app ends.
  --sweep) sweep_dead ;;
  *) start "$@" ;;
esac
