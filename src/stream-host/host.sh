# A cluster host: one user's streamed sessions on the GPU node, a pod each
# (docs/streaming-plan.md, "Cluster host"; deployment in docs/stream-host.md).

usage() {
  cat <<'EOF'
usage: gotg-stream-host <command>

In the pod:
  seed [root]      init container: this image's closure into the PVC's /nix,
                   the shared library, this user's Wolf config, stale tokens revoked
  wolf             the Wolf container's command: this slot's ports, then Wolf
  session          Wolf's app: a session token, then gotg-stream-session
  inputs           follow Wolf's pads into this pod's /dev/input
  nodes            (wolf, started by it) nodes for this container's uinput devices
  beat             register on /stream/hosts every minute while Wolf answers
  bridge           the browser's gate and bridge on this slot's ports, paired with Wolf
  ready            exit 0 once Wolf answers on this slot

By hand (kubectl exec):
  pair <pin>       complete the one Moonlight waiting to pair
  clients          the paired Moonlight clients
  pads             (-c wolf) Wolf's uhid pads, their input nodes, the HID modules
  ports [slot]     the slot's ports, as NAME=port lines
  sweep            revoke every session token this user holds
  wolf-config <dir>  write this user's Wolf config under <dir>, if it has none

Environment:
  GOTG_STREAM_USER             whose pod this is (the host token's user)
  GOTG_STREAM_SLOT             the user's port block, 0-17 (default 0)
  GOTG_SERVICE_URL             the GOTG service holding the token store
  GOTG_STREAM_HOST_TOKEN_FILE  the user's host token (default /run/secrets/gotg-stream/token)
  GOTG_STREAM_ADDRESS          the node's address, as Moonlight reaches it
  GOTG_STREAM_HOME             a session's HOME (default: /home/retro, which must be a mount)
  GOTG_STREAM_HOST_NAME, GOTG_STREAM_GPU, GOTG_STREAM_CAPACITY
                               the registry entry (defaults: cluster, "", 2)
  GOTG_BRIDGE_STATE            the bridge's pairing, kept across restarts (default /var/lib/gotg-bridge)
EOF
}

die() {
  printf 'gotg-stream-host: %s\n' "$*" >&2
  exit 1
}

log() { printf 'gotg-stream-host: %s\n' "$*" >&2; }

self="$(readlink -f "${BASH_SOURCE[0]}")"

stream_user() {
  local user="${GOTG_STREAM_USER:-}"
  [[ "$user" =~ ^[a-z0-9][a-z0-9_-]{0,31}$ ]] || die "GOTG_STREAM_USER is not a user: ${user:-unset}"
  printf '%s' "$user"
}

# Where this user's copy of the host lives on the PVC; per user, so rolling one
# user's pod to a new image moves nobody else's sessions.
host_root() { printf '/nix/var/gotg/hosts/%s' "$(stream_user)"; }

api() {
  local method="$1" path="$2" body="${3:-}" file="${GOTG_STREAM_HOST_TOKEN_FILE:-/run/secrets/gotg-stream/token}"
  [[ -n "${GOTG_SERVICE_URL:-}" ]] || die "no GOTG_SERVICE_URL"
  [[ -r "$file" ]] || die "no host token at $file"
  local reply http
  # The reply stays in memory: the image's containers may have no /tmp.
  # From a file, not argv: argv is readable in /proc by anything in the pod.
  reply="$(curl -sS --max-time 20 -X "$method" -w '\n%{http_code}' \
    -H @<(printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' <"$file")") \
    ${body:+-H 'Content-Type: application/json' -d "$body"} \
    "${GOTG_SERVICE_URL%/}$path")" || reply=$'\n000'
  http="${reply##*$'\n'}"
  reply="${reply%$'\n'*}"
  if [[ "$http" != 2?? ]]; then
    # The service's own reason: a missing stream grant names the command that gives it.
    log "$method $path: ${http/#000/no answer} $(jq -r '.error // empty' 2>/dev/null <<<"$reply")"
    return 1
  fi
  printf '%s\n' "$reply"
}

seed() {
  local root="${1:-/mnt}" user env="${GOTG_STREAM_HOST_ENV:-}"
  user="$(stream_user)"
  [[ -n "$env" && -d "$env" ]] || die "GOTG_STREAM_HOST_ENV: seed runs from the stream-host image"
  # Registered in the PVC's own store database, so the games the session builds
  # later are ordinary Nix builds against it.
  nix copy --no-check-sigs --to "local?root=$root" "$env"
  mkdir -p "$root/nix/var/gotg/hosts" "$root/nix/var/nix/gcroots"
  ln -sfn "$env" "$root$(host_root)"
  ln -sfn "$(host_root)" "$root/nix/var/nix/gcroots/gotg-stream-host-$user"
  # One library for every user: a game built for one is there for the next.
  if [[ ! -f "$root/nix/var/gotg/library/flake.nix" ]]; then
    mkdir -p "$root/nix/var/gotg/library"
    install -m 644 "$LIBRARY_TEMPLATE/flake.nix" "$root/nix/var/gotg/library/flake.nix"
  fi
  wolf_config "$root/wolf" "$user"
  sweep || log "left any stale session tokens to expire (24 h): the sweep was refused"
}

# A pod that restarts took its sessions with it, and their tokens with them.
sweep() {
  local listing name
  listing="$(api GET /stream/sessions)" || return 1
  while IFS= read -r name; do
    [[ -n "$name" ]] && revoke "$name"
  done < <(jq -r '.sessions[]' <<<"$listing")
}

revoke() {
  api DELETE "/stream/sessions/$1" >/dev/null && log "revoked $1"
}

session() {
  local user answer name token root netrc
  user="$(stream_user)"
  root="$(host_root)"
  session_home
  answer="$(api POST /stream/sessions)" || die "the service would not start a session for $user"
  name="$(jq -r .name <<<"$answer")"
  token="$(jq -r .token <<<"$answer")"
  netrc="$(session_netrc "$name" "$token")"
  # Wolf ends a session by killing its process group, so the revocation waits
  # outside it, on this pid: exec keeps it the picker's, then the game's.
  setsid -f "$self" revoke-after "$$" "$name" "$netrc" </dev/null >/dev/null 2>&1
  export GOTG_STREAM_TOKEN="$token" GOTG_STREAM_USER="$user"
  export GOTG_LIBRARY="${GOTG_LIBRARY:-/nix/var/gotg/library}"
  export PATH="$root/bin:$PATH"
  # The PVC's store, written by every user's pod and no daemon; the library's
  # catalog input is fetched with this session's token.
  export NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG
}experimental-features = nix-command flakes
build-users-group =
sandbox = false
netrc-file = $netrc"
  session_library
  session_catalog
  # danstick finds pads in sysfs and never retries one it failed to open
  # (danstick#5): Wolf's pad, plugged as the stream connected, needs its
  # node before the picker starts danstick.
  GOTG_STREAM_NODES_ONCE=1 "$NODES_PYTHON" -I "$NODES_SCRIPT" || log "could not publish this container's input devices"
  session_display
  # Wolf's compositor has no layer-shell and no Xwayland, so the overlay had
  # nowhere to draw; inside cage it takes its X11 way, as in QA. pixman: the
  # session's GL is mesa in software, whose buffers are shm.
  # Inside cage its Xwayland is the overlay's alone: with DISPLAY set, SDL
  # took X11 for the picker, found no GLX on node3 and segfaulted. On Wayland
  # the picker (and its games) run as they did on Wolf.
  export WLR_RENDERER="${WLR_RENDERER:-pixman}"
  # On node3 the picker's GL was the node's, which a pixman cage cannot take:
  # every renderer, and so the plain window too, was "Parameter 'renderer' is
  # invalid". nixpkgs' mesa in software draws into shm.
  if [[ "$WLR_RENDERER" == pixman && -d "$SESSION_MESA/lib/dri" ]]; then
    export GOTG_FOREIGN_GL=1 LIBGL_ALWAYS_SOFTWARE=1
  fi
  # shellcheck disable=SC2016 # expanded inside cage, where DISPLAY is set
  exec "${GOTG_STREAM_CAGE:-cage}" -d -- \
    "$BASH" -c "$(cat <<'INSIDE'
# cage's output is wlroots' nested default, 1280x720, whatever Wolf asks:
# the picker was pillarboxed in it. Wolf names the stream's size.
if [[ -n "${GAMESCOPE_WIDTH:-}" && -n "${GAMESCOPE_HEIGHT:-}" ]]; then
  output="$("$2" | sed -n '1s/ .*//p')"
  "$2" --output "$output" --custom-mode "${GAMESCOPE_WIDTH}x${GAMESCOPE_HEIGHT}" ||
    echo "gotg-stream-host: could not size cage's $output to ${GAMESCOPE_WIDTH}x${GAMESCOPE_HEIGHT}" >&2
fi
# cage's Xwayland is lazy, and restarted on node3 between two painters: one
# client for the session keeps it up.
"$1" -display "$DISPLAY" -root -spy >/dev/null 2>&1 &
shift 2
export GOTG_OVERLAY_DISPLAY="${DISPLAY:-}"
unset DISPLAY
exec "$@"
INSIDE
)" overlay-display "$XPROP" "${GOTG_STREAM_WLR_RANDR:-$WLR_RANDR}" \
    gotg-stream-session --id "${name##*-stream-}" --backend "$RUNNER"
}

# cage connects to Wolf's display as it starts, and Wolf starts the app first.
session_display() {
  local socket="${WAYLAND_DISPLAY:-}" i
  [[ -n "$socket" ]] || die "no WAYLAND_DISPLAY: Wolf runs the session on its compositor"
  [[ "$socket" == /* ]] || socket="${XDG_RUNTIME_DIR:-/run/user/wolf}/$socket"
  for ((i = 0; i < ${GOTG_STREAM_WAIT:-30} * 10; i++)); do
    [[ -S "$socket" ]] && return 0
    sleep 0.1
  done
  die "no display socket at $socket"
}

# Wolf runs as root with HOME=/root, which goes with the container; the
# user's home is the PVC's home/<user>, mounted where upstream's apps keep it.
session_home() {
  local home="${GOTG_STREAM_HOME:-/home/retro}"
  if [[ -z "${GOTG_STREAM_HOME:-}" ]] && ! mountpoint -q "$home"; then
    die "$home is not mounted: the session's state would go with the container"
  fi
  [[ -d "$home" && -w "$home" ]] || die "no writable home at $home"
  export HOME="$home"
  unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_CACHE_HOME GOTG_STATE_DIR
}

# Nix authenticates the catalog fetch only through a netrc; this one lives as
# long as the session's token does.
session_netrc() {
  local name="$1" token="$2" dir host
  dir="${XDG_RUNTIME_DIR:-/tmp}/gotg-stream-host"
  host="${GOTG_SERVICE_URL#*://}"
  host="${host%%[/:]*}"
  mkdir -p "$dir"
  chmod 700 "$dir"
  (umask 077 && printf 'machine %s login gotg password %s\n' "$host" "$token" >"$dir/$name.netrc")
  printf '%s' "$dir/$name.netrc"
}

# A game is built from the library, so its client and the killswitch beside it
# are the library's GOTG: one locked once, behind the picker's (a cluster
# session's game had no overlay that the picker had). Pinned to this image's.
session_library() {
  local rev="${GOTG_STREAM_REV:-$GOTG_REV}" locked lock="$GOTG_LIBRARY/flake.lock"
  [[ -n "$rev" ]] || return 0
  locked="$(jq -r '.nodes.gotg.locked.rev // empty' "$lock" 2>/dev/null)" || locked=""
  [[ "$locked" != "$rev" ]] || return 0
  log "pinning $GOTG_LIBRARY's GOTG to this image's ${rev:0:12} (was ${locked:-unlocked})"
  "${GOTG_NIX:-nix}" flake lock --override-input gotg "github:dscrawford/GamesOnTheGo/$rev" "$GOTG_LIBRARY" >&2 ||
    log "could not pin the library's GOTG; games run ${locked:-what it locks}"
}

# The picker only reads a catalog; a fresh home has none.
session_catalog() {
  local state="$HOME/.local/state/gotg"
  [[ -s "$state/manifest.json" ]] && return 0
  log "no catalog in $state: fetching the one $GOTG_LIBRARY pins"
  gotg refresh >&2 || die "no catalog could be fetched (see $state/catalog-update.log)"
}

revoke_after() {
  local pid="$1" name="$2" netrc="${3:-}"
  while kill -0 "$pid" 2>/dev/null; do
    sleep 5
  done
  [[ -z "$netrc" ]] || rm -f "$netrc"
  revoke "$name"
}

# The browser client's end (src/bridge): pairs with this pod's Wolf over its
# socket, so nobody types a PIN, and offers browsers the node's address alone.
bridge() {
  local state="${GOTG_BRIDGE_STATE:-/var/lib/gotg-bridge}"
  stream_user >/dev/null
  [[ -n "${GOTG_STREAM_ADDRESS:-}" ]] || die "no GOTG_STREAM_ADDRESS: the node's address for browsers"
  [[ -n "${GOTG_SERVICE_URL:-}" ]] || die "no GOTG_SERVICE_URL"
  export_slot_ports
  mkdir -p "$state"
  export GOTG_BRIDGE_STATE="$state" GOTG_STREAM_HOST_NAME="${GOTG_STREAM_HOST_NAME:-cluster}"
  export GOTG_STREAM_HOST_TOKEN_FILE="${GOTG_STREAM_HOST_TOKEN_FILE:-/run/secrets/gotg-stream/token}"
  log "the browser's gate on TCP $GOTG_BRIDGE_GATE_PORT, WebRTC on UDP $GOTG_BRIDGE_UDP_PORTS"
  exec "${GOTG_STREAM_BRIDGE:-$BRIDGE_BIN}" serve \
    --port "$GOTG_BRIDGE_GATE_PORT" --bridge-port "$GOTG_BRIDGE_PORT" --udp "$GOTG_BRIDGE_UDP_PORTS" \
    --address "$GOTG_STREAM_ADDRESS" --host-port "$WOLF_HTTP_PORT" --wolf "$(wolf_socket)"
}

ready() { curl -fsS --max-time 5 -o /dev/null "http://127.0.0.1:$(stream_port)/serverinfo"; }

# Registered as the user, not the shared `stream` principal: this pod is one
# person's, and the registry shows a user's hosts to that user alone.
beat() {
  local name="${GOTG_STREAM_HOST_NAME:-cluster}" body
  [[ -n "${GOTG_STREAM_ADDRESS:-}" ]] || die "no GOTG_STREAM_ADDRESS: the node's address for Moonlight"
  export_slot_ports
  body="$(jq -nc --arg name "$name" --arg backend "$RUNNER" --arg address "$GOTG_STREAM_ADDRESS" \
    --argjson port "$WOLF_HTTP_PORT" --arg gpu "${GOTG_STREAM_GPU:-}" \
    --argjson capacity "${GOTG_STREAM_CAPACITY:-2}" --argjson gate "$GOTG_BRIDGE_GATE_PORT" \
    '{$name, $backend, $address, $port, $gpu, $capacity, $gate}')"
  trap 'api DELETE "/stream/hosts/$name" >/dev/null 2>&1 || true; exit 0' TERM INT
  # Logged on a change only: once registered, and again after any gap.
  local registered=""
  while :; do
    if ! ready; then
      log "Wolf is not answering on $(stream_port); not registering"
      registered=""
    elif ! api POST /stream/hosts "$body" >/dev/null; then
      log "the registry missed a heartbeat"
      registered=""
    elif [[ -z "$registered" ]]; then
      log "registered $name ($GOTG_STREAM_ADDRESS:$(stream_port)) for $(stream_user)"
      registered=1
    fi
    sleep "${GOTG_STREAM_HEARTBEAT:-60}" &
    wait $!
  done
}

case "${1:-}" in
  -h | --help | "") usage ;;
  seed) seed "${2:-}" ;;
  wolf) wolf_run ;;
  session) session ;;
  sweep) sweep ;;
  revoke-after) revoke_after "${2:?}" "${3:?}" "${4:-}" ;;
  inputs) inputs ;;
  nodes) shift; nodes "$@" ;;
  pads) pads ;;
  beat) beat ;;
  bridge) bridge ;;
  ready) ready ;;
  pair) pair "${2:-}" ;;
  clients) clients ;;
  wolf-config) wolf_config "${2:?wolf-config <dir>}" "$(stream_user)" ;;
  ports) slot_ports "${2:-${GOTG_STREAM_SLOT:-0}}" ;;
  *) die "unknown command: $1 (--help)" ;;
esac
