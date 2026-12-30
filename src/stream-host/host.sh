# A cluster host: one user's streamed sessions on the GPU node, a pod each
# (docs/streaming-plan.md, "Cluster host"; deployment in docs/stream-host.md).

usage() {
  cat <<'EOF'
usage: gotg-stream-host <command>

In the pod:
  seed [root]      init container: this image's closure into the PVC's /nix,
                   the shared library, this user's Wolf config, stale tokens revoked
  wolf             the Wolf container's command: this slot's ports, then Wolf
  session          Wolf's app "GOTG": a session token, then the picker in gamescope
  game             Wolf's app "GOTG game": claim this host's request, play it in gamescope
  gpu              (wolf, started by it) /run/opengl-driver from the mounted NVIDIA userspace
  inputs           follow Wolf's pads into this pod's /dev/input
                   and end a session its client left (GOTG_STREAM_END_AFTER, 30 s)
  nodes            (wolf, started by it) nodes for this container's uinput devices
  beat             register on /stream/hosts every minute while Wolf answers, and
                   read the host inbox (pairing PINs) through Wolf's socket
  bridge           the browser's gate and bridge on this slot's ports, paired with Wolf
  ready            exit 0 once Wolf answers on this slot

By hand (kubectl exec):
  pair <pin>       complete the one Moonlight waiting to pair
  clients          the paired Moonlight clients
  pads             (-c wolf) Wolf's uhid pads, their input nodes, the HID modules
  ports [slot]     the slot's ports, as NAME=port lines
  sweep            revoke every session token this user holds
  wolf-config <dir>  write this user's Wolf config under <dir>, or add "GOTG game" to it

Environment:
  GOTG_STREAM_USER             whose pod this is (the host token's user)
  GOTG_STREAM_SLOT             the user's port block, 0-17 (default 0)
  GOTG_SERVICE_URL             the GOTG service holding the token store
  GOTG_STREAM_HOST_TOKEN_FILE  the user's host token (default /run/secrets/gotg-stream/token)
  GOTG_STREAM_ADDRESS          the node's address, as Moonlight reaches it
  GOTG_STREAM_EXTRA_ADDRESSES  more addresses offered to browsers, comma-separated (the node's tailnet IP)
  GOTG_STREAM_HOME             a session's HOME (default: /home/retro, which must be a mount)
  GOTG_STREAM_HOST_NAME, GOTG_STREAM_GPU, GOTG_STREAM_CAPACITY
                               the registry entry (defaults: cluster, "", 2)
  GOTG_STREAM_PLATFORMS        the platforms offered for one game (default: "n64 3ds")
  GOTG_BRIDGE_STATE            the bridge's pairing, kept across restarts (default /var/lib/gotg-bridge)
EOF
}

die() {
  printf 'gotg-stream-host: %s\n' "$*" >&2
  # What a claimed request is told before the app gives up on it.
  [[ -z "${ON_DIE:-}" ]] || "$ON_DIE" "$*" || true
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
  reply="$(curl -sS --max-time "${API_MAX_TIME:-20}" -X "$method" -w '\n%{http_code}' \
    -H @<(printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' <"$file")") \
    ${body:+-H 'Content-Type: application/json' -d "$body"} \
    "${GOTG_SERVICE_URL%/}$path")" || reply=$'\n000'
  http="${reply##*$'\n'}"
  reply="${reply%$'\n'*}"
  if [[ "$http" != 2?? ]]; then
    # The service's own reason: a missing stream grant names the command that gives it.
    log "$method $path: ${http/#000/no answer} $(jq -r '.error // empty' 2>/dev/null <<<"$reply")"
    # 2: the service refused what was sent, not that it was sent.
    [[ "$http" != 400 ]] || return 2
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

# A session's token, home, store and library, and its watcher, outside the
# group Wolf kills: exec keeps this pid the app's to the end.
session_start() {
  local user answer token root
  user="$(stream_user)"
  root="$(host_root)"
  session_home
  answer="$(api POST /stream/sessions)" || die "the service would not start a session for $user"
  SESSION_NAME="$(jq -r .name <<<"$answer")"
  token="$(jq -r .token <<<"$answer")"
  SESSION_DIR="$(session_dir)"
  session_credentials "$SESSION_NAME" "$token"
  export GOTG_STREAM_TOKEN="$token" GOTG_STREAM_USER="$user"
  export GOTG_LIBRARY="${GOTG_LIBRARY:-/nix/var/gotg/library}"
  export PATH="$root/bin:$PATH"
  # The PVC's store, written by every user's pod and no daemon; the library's
  # catalog input is fetched with this session's token.
  export NIX_CONFIG="${NIX_CONFIG:+$NIX_CONFIG
}experimental-features = nix-command flakes
build-users-group =
sandbox = true
netrc-file = $SESSION_DIR/$SESSION_NAME.netrc"
  setsid -f "$self" "$@" "$$" "$SESSION_NAME" </dev/null >/dev/null 2>&1
  homeless_shelter
  session_library
  session_catalog
  # danstick finds pads in sysfs and never retries one it failed to open
  # (danstick#5): Wolf's pad, plugged as the stream connected, needs its
  # node before the picker starts danstick.
  GOTG_STREAM_NODES_ONCE=1 "$NODES_PYTHON" -I "$NODES_SCRIPT" || log "could not publish this container's input devices"
  session_display
}

# "GOTG": the picker in gamescope on the GPU, the way "GOTG game" runs a game.
session() {
  session_start revoke-after
  local run="$SESSION_DIR/$SESSION_NAME.run"
  # gotg-stream-session runs its picker with no arguments.
  printf '#!%s\nexec %q game-run %q picker-play\n' "$BASH" "$self" "$self" >"$run"
  chmod 700 "$run"
  GOTG_PICKER="$run" exec gotg-stream-session --id "${SESSION_NAME##*-stream-}" --backend "$RUNNER"
}

# Inside gamescope. With Wolf's socket a wayland-first window would open beside
# gamescope, not in it: the picker and its games are X clients of its Xwayland.
picker_play() {
  gpu_witness &
  glx_check &
  unset WAYLAND_DISPLAY
  exec gotg-ui
}

# gamescope connects to Wolf's display as it starts, and Wolf starts the app first.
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

session_dir() {
  local dir="${XDG_RUNTIME_DIR:-/tmp}/gotg-stream-host"
  mkdir -p "$dir"
  chmod 700 "$dir"
  printf '%s' "$dir"
}

# A netrc for Nix's catalog fetch, and an api.json for the watcher's saves push
# that the session's own sweep cannot remove.
session_credentials() {
  local name="$1" token="$2" dir host
  dir="$(session_dir)"
  host="${GOTG_SERVICE_URL#*://}"
  host="${host%%[/:]*}"
  (
    umask 077
    printf 'machine %s login gotg password %s\n' "$host" "$token" >"$dir/$name.netrc"
    mkdir -p "$dir/$name.config"
    jq -n --arg url "$GOTG_SERVICE_URL" --arg token "$token" '{url: $url, token: $token}' >"$dir/$name.config/api.json"
  )
}

# A game is built from the library, so its client and the killswitch beside it
# are the library's GOTG: one locked once, behind the picker's (a cluster
# session's game had no overlay that the picker had). Pinned to this image's.
# The PVC's store has no daemon, so this container's root builds. Sandboxed
# (privileged, root: Nix needs no build users), a builder's HOME is its own;
# without, the first one to make /homeless-shelter failed every source build
# after it (node3, DK64). One a fallback left is removed, and said.
homeless_shelter() {
  local home="${GOTG_HOMELESS:-/homeless-shelter}"
  [[ -e "$home" ]] || return 0
  log "a build left $home (Nix refuses to build while it exists); removing it"
  rm -rf "$home" || log "could not remove $home"
}

# This image's commit, from the service the session's netrc is for: the
# repository is private.
session_source() { printf 'tarball+%s/source/%s' "${GOTG_SERVICE_URL%/}" "$1"; }

session_library() {
  local rev="${GOTG_STREAM_REV:-$GOTG_REV}" locked lock="$GOTG_LIBRARY/flake.lock"
  [[ -n "$rev" ]] || return 0
  locked="$(jq -r '.nodes.gotg.locked.rev // empty' "$lock" 2>/dev/null)" || locked=""
  [[ "$locked" != "$rev" ]] || return 0
  log "pinning $GOTG_LIBRARY's GOTG to this image's ${rev:0:12} (was ${locked:-unlocked})"
  "${GOTG_NIX:-nix}" flake lock --override-input gotg "$(session_source "$rev")" "$GOTG_LIBRARY" >&2 ||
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
  local pid="$1" name="$2" dir
  dir="$(session_dir)"
  while kill -0 "$pid" 2>/dev/null; do
    sleep "${GOTG_STREAM_WATCH:-1}"
  done
  session_reap "$name"
  rm -rf "$dir/$name".*
  revoke "$name"
}

# What outlived the session's group, found by its runtime dir (gotg-stream-session's).
# Wolf reads the app's output until EOF before it calls the app ended, and a
# portal left holding it kept the next launch from starting (node3, #109).
session_reap() {
  local runtime proc="${GOTG_STREAM_PROC:-/proc}" env pid pids=() pushing=() names="" mount waited
  runtime="${GOTG_STREAM_DIR:-${XDG_RUNTIME_DIR:-/run/user/wolf}/gotg-stream}/${1##*-stream-}/runtime"
  for env in "$proc"/[0-9]*/environ; do
    pid="${env%/environ}"
    pid="${pid##*/}"
    [[ "$pid" != "$$" && "$pid" != "$BASHPID" ]] || continue
    # Not a pipe: grep leaves at its match, and under pipefail tr's SIGPIPE on a long environ missed it.
    grep -qxF "XDG_RUNTIME_DIR=$runtime" < <(tr '\0' '\n' <"$env" 2>/dev/null) || continue
    # The kill switch's push after the menu's Exit: cut, the game's last saves never went up.
    if [[ "$(tr '\0' ' ' <"$proc/$pid/cmdline" 2>/dev/null)" == *" saves push "* ]]; then
      pushing+=("$pid")
      continue
    fi
    pids+=("$pid")
    names+=" $(cat "$proc/$pid/comm" 2>/dev/null)($pid)"
  done
  if ((${#pids[@]})); then
    log "$1 left${names}; ending them"
    "${GOTG_STREAM_KILL:-kill}" -TERM "${pids[@]}" 2>/dev/null || true
    sleep "${GOTG_STREAM_REAP_GRACE:-1}"
    "${GOTG_STREAM_KILL:-kill}" -KILL "${pids[@]}" 2>/dev/null || true
  fi
  # Its token is revoked next: the push has to be done by then.
  for pid in ${pushing[@]+"${pushing[@]}"}; do
    log "$1 is pushing saves (pid $pid); waiting for it"
    waited=0
    while kill -0 "$pid" 2>/dev/null && ((waited++ < ${GOTG_STREAM_PUSH_WAIT:-120} * 10)); do sleep 0.1; done
  done
  # A document portal's FUSE mount: rm cannot clear it, and the next session's sweep failed on it.
  while read -r mount; do
    "${GOTG_STREAM_UMOUNT:-umount}" -l "$mount" 2>/dev/null || log "could not unmount $mount"
  done < <(awk -v r="$runtime" '$5 == r || index($5, r "/") == 1 { print $5 }' \
    "${GOTG_STREAM_MOUNTINFO:-/proc/self/mountinfo}" 2>/dev/null | sort -r)
}

# "GOTG game": the oldest request for this host, streamed as one game in
# gamescope on the GPU (docs/streaming-per-game.md §2, §9). No picker.
game() {
  local host request id key variant version
  stream_user >/dev/null
  host="${GOTG_STREAM_HOST_NAME:-cluster}"
  if ! request="$(api POST /stream/requests/claim "$(jq -nc --arg host "$host" '{$host}')")"; then
    log "no request to claim for $host: started from Moonlight's own list"
    session_display
    game_run "$NOTICE_PYTHON" -I "$NOTICE_SCRIPT" "Pick a game on your device"
  fi
  id="$(jq -r '.id // empty' <<<"$request")"
  key="$(jq -r '.game // empty' <<<"$request")"
  variant="$(jq -r '.variant // empty' <<<"$request")"
  version="$(jq -r '.version // empty' <<<"$request")"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]] || die "the claim answered no request id"
  GAME_REQUEST="$id"
  ON_DIE=game_refused
  [[ "$key" =~ ^[a-z0-9_-]+/[A-Za-z0-9._-]+$ ]] || die "not a game: $key"
  [[ "$variant" =~ ^[A-Za-z0-9._-]*$ && "$variant" != -* ]] || die "not a variant: $variant"
  [[ "$version" =~ ^[A-Za-z0-9._+-]*$ ]] || die "not a version: $version"
  log "request $id: $key${variant:+ ($variant)}${version:+ version $version}"

  saves_settled "$id" "$key"
  session_start game-after "$id" "$key" "$variant"
  busy_says streaming "$key" "" >"$(busy_file "$SESSION_NAME")"
  ON_DIE=""
  request_state "$id" claimed "starting" >/dev/null || log "request $id: could not say it is starting"

  local run="$SESSION_DIR/$SESSION_NAME.run"
  export GOTG_STREAM_REQUEST="$id"
  export GOTG_STREAM_GAME="$key" GOTG_STREAM_GAME_VARIANT="$variant" GOTG_STREAM_GAME_VERSION="$version"
  export GOTG_STREAM_GAME_STATUS="$SESSION_DIR/$SESSION_NAME.status"
  # gotg-stream-session runs its picker with no arguments.
  printf '#!%s\nexec %q game-run %q game-play\n' "$BASH" "$self" "$self" >"$run"
  chmod 700 "$run"
  GOTG_PICKER="$run" exec gotg-stream-session --id "${SESSION_NAME##*-stream-}" --backend "$RUNNER"
}

game_refused() {
  request_state "$GAME_REQUEST" refused "$1" >/dev/null
}

request_state() {
  api POST "/stream/requests/$1" "$(jq -nc --arg state "$2" --arg reason "$3" '{$state, $reason}')"
}

# The registry's busy is printable text up to 64 characters (src/gotg/hosts.py):
# a game id past that is cut, and says so with an ellipsis.
BUSY_MAX=64
busy_text() {
  jq -nr --arg verb "$1 " --arg key "$2" --arg after "$3" --argjson max "$BUSY_MAX" \
    '($max - ($verb + $after | length)) as $room
     | $verb + (if ($key | length) > $room then $key[:$room - 1] + "…" else $key end) + $after'
}

# A session's busy file: its busy text, then its game for saves_settled.
busy_says() { busy_text "$@" && printf '%s\n' "$2"; }

busy_file() {
  local dir
  dir="$(shared_file busy.d)"
  mkdir -p "$dir"
  printf '%s/%s' "$dir" "$1"
}

# The newest session's busy text, or none while every session in Wolf has lost
# its client: the owner's next launch ends those (the bridge's hand-over), so
# a closed game's grace does not make his own host busy to him.
busy_now() {
  local newest
  newest="$(find "$(busy_file "")" -maxdepth 1 -type f -printf '%T@ %p\n' 2>/dev/null | sort -n | tail -1)"
  [[ -n "$newest" ]] || return 0
  ! clients_gone || return 0
  head -1 "${newest#* }"
}

clients_gone() {
  local away live sid
  away="$(shared_file clientless)"
  [[ -n "$(find "$away" -mindepth 1 -maxdepth 1 2>/dev/null | head -1)" ]] || return 1
  live="$(wolf_api GET /api/v1/sessions 2>/dev/null | jq -r '.sessions[]?.client_id // empty | tostring')" || return 1
  [[ -n "$live" ]] || return 1
  while IFS= read -r sid; do
    [[ "$sid" =~ ^[0-9]{1,20}$ && -e "$away/$sid" ]] || return 1
  done <<<"$live"
}

# A game's saves, while the session before still pushes them, would be pulled stale.
saves_settled() {
  local id="$1" key="$2" waited=0 limit="${GOTG_STREAM_SAVES_WAIT:-120}"
  while awk 'FNR == 2' "$(busy_file "")"/* 2>/dev/null | grep -qxF -- "$key"; do
    if ((waited == 0)); then
      log "request $id: waiting for the last $key session to end and push its saves"
      request_state "$id" claimed "waiting for the last $key session's saves" >/dev/null || true
    fi
    if ((waited >= limit)); then
      log "request $id: still waiting after ${limit}s; starting anyway"
      return 0
    fi
    sleep "${GOTG_STREAM_SAVES_POLL:-1}"
    waited=$((waited + 1))
  done
}

# What beat reads from the wolf container: busy while a game streams (one at a
# time here), and the games this pod has built.
shared_file() {
  local dir="${GOTG_STREAM_SHARED:-/run/user/wolf}/gotg-stream-host"
  mkdir -p "$dir"
  printf '%s' "$dir/$1"
}

# A game's root under games/ is platform.region.name[.variant] (library-play.sh);
# the registry wants each build as platform/region.name[.variant].
games_list() {
  local games="${GOTG_STREAM_HOME:-/home/retro}/.local/state/gotg/games" root name
  for root in "$games"/*; do
    name="${root##*/}"
    [[ -e "$root/bin" && "$name" =~ ^([a-z0-9][a-z0-9_-]*)\.([a-z]{3,5}\.[a-z0-9][a-z0-9_]*(\.[a-z0-9][a-z0-9_-]*)?)$ ]] || continue
    printf '%s/%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
  done | LC_ALL=C sort -u >"$(shared_file games)"
}

# gamescope is the one window on Wolf's display, at the stream's size: an
# emulator's second window and an X11 game's (Azahar) land inside it, on the GPU.
game_run() {
  local w="${GAMESCOPE_WIDTH:-1280}" h="${GAMESCOPE_HEIGHT:-720}" r="${GAMESCOPE_REFRESH:-60}"
  local env="${GOTG_GPU_DIR:-/run/gotg/gpu}/env" key value
  unset DISPLAY
  # With gamescope's DISPLAY and no bus, libdbus autolaunches one: a forked
  # dbus-daemon and its portals outlived the session (node3, #109). The pod has none.
  export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=/dev/null}"
  # What gpu found missing from /run/opengl-driver, and where it put it instead.
  if [[ -r "$env" ]]; then
    while IFS='=' read -r key value; do
      if [[ "$key" =~ ^[A-Z_]+$ ]]; then export "$key=$value"; fi
    done <"$env"
  fi
  exec "${GOTG_STREAM_GAMESCOPE:-gamescope}" --backend wayland -W "$w" -H "$h" -w "$w" -h "$h" -r "$r" -f -- "$@"
}

# Inside gamescope. The status tells the watcher gotg play ended (and pushed
# its saves) rather than being killed with Wolf's group.
game_play() {
  local status=0 key="$GOTG_STREAM_GAME" args=("$GOTG_STREAM_GAME") root notice=""
  [[ -z "${GOTG_STREAM_GAME_VARIANT:-}" ]] || args+=("$GOTG_STREAM_GAME_VARIANT")
  [[ -z "${GOTG_STREAM_GAME_VERSION:-}" ]] || args+=(--version "$GOTG_STREAM_GAME_VERSION")
  root="$HOME/.local/state/gotg/games/${key/\//.}${GOTG_STREAM_GAME_VARIANT:+.$GOTG_STREAM_GAME_VARIANT}"
  # A first play here builds the game's environment, minutes of it: the
  # stream says so instead of staying black, and so does the request.
  if [[ ! -e "$root/bin" ]]; then
    request_state "$GOTG_STREAM_REQUEST" claimed "building $key, a first play on this host" >/dev/null || true
    GOTG_STREAM_NOTICE_SECONDS=3600 "$NOTICE_PYTHON" -I "$NOTICE_SCRIPT" "Building $(game_title "$key")..." &
    notice=$!
  fi
  game_started "$root" "$notice" &
  local said="$GOTG_STREAM_GAME_STATUS.log"
  [[ -z "$notice" ]] || build_progress "$key" "$root" "$said" &
  gpu_witness &
  glx_check &
  gotg play "${args[@]}" 2> >(tee -a "$said" >&2) || status=$?
  if ((status != 0)) && [[ -n "$notice" && ! -e "$root/bin" ]]; then
    build_failed "$key" "$said" >"$GOTG_STREAM_GAME_STATUS.reason"
  fi
  printf '%s\n' "$status" >"$GOTG_STREAM_GAME_STATUS"
  local helpers
  mapfile -t helpers < <(jobs -p)
  ((${#helpers[@]} == 0)) || kill "${helpers[@]}" 2>/dev/null || true
  exit "$status"
}

# The request says which derivation a first play is building, as it changes,
# so minutes of it are visibly alive.
build_progress() {
  local key="$1" root="$2" said="$3" now last="" steps
  until [[ -e "$root/bin" ]]; do
    sleep "${GOTG_STREAM_PROGRESS_EVERY:-10}"
    now="$(grep -o "building '/nix/store/[^']*'" "$said" 2>/dev/null | tail -1)" || now=""
    now="${now#*/nix/store/*-}"
    now="${now%\'}"
    now="${now%.drv}"
    [[ -n "$now" && "$now" != "$last" ]] || continue
    last="$now"
    steps="$(grep -c "building '/nix/store/" "$said" 2>/dev/null)" || steps=0
    request_state "$GOTG_STREAM_REQUEST" claimed \
      "$(jq -nr --arg t "building $key, a first play on this host: $now ($steps built or building)" '$t[:200]')" \
      >/dev/null || true
  done
}

# The build's own first error, as the owner reads it.
build_failed() {
  local key="$1" said="$2" error
  error="$(grep -m1 '^error:' "$said" 2>/dev/null | sed 's/^error: *//')" || error=""
  jq -nr --arg t "${GOTG_STREAM_HOST_NAME:-cluster} could not build $key${error:+: $error}" \
    '$t | gsub("[^[:print:]]"; " ") | .[:200]'
}

game_title() {
  jq -r --arg p "${1%%/*}" --arg id "${1#*/}" 'first(.games[]? | select(.platform == $p and .id == $id) | .title) // empty' \
    "$HOME/.local/state/gotg/manifest.json" 2>/dev/null | grep . || printf '%s' "$1"
}

# The game's root is made when its build ends, just before the emulator starts.
game_started() {
  local root="$1" notice="$2"
  until [[ -e "$root/bin" ]]; do sleep 1; done
  [[ -z "$notice" ]] || kill "$notice" 2>/dev/null || true
  games_list || log "could not list this pod's games"
  request_state "$GOTG_STREAM_REQUEST" playing "" >/dev/null || log "request $GOTG_STREAM_REQUEST: could not say it is playing"
}

# Proof of where each of the session's programs draws, once each: the GL or
# Vulkan driver it has mapped, NVIDIA's or mesa's software one.
gpu_witness() {
  local proc="${GOTG_STREAM_PROC:-/proc}" sid seen=" " pid stat comm maps verdict i
  sid="$(session_id "$proc/${GOTG_STREAM_WITNESS_SELF:-$$}/stat")" || return 0
  for ((i = 0; i < ${GOTG_STREAM_WITNESS_ROUNDS:-24}; i++)); do
    sleep "${GOTG_STREAM_WITNESS_EVERY:-5}"
    for stat in "$proc"/[0-9]*/stat; do
      pid="${stat%/stat}"
      [[ "$(session_id "$stat" 2>/dev/null)" == "$sid" ]] || continue
      comm="$(cat "$pid/comm" 2>/dev/null)" || continue
      maps="$(grep -oE 'lib(nvidia-glcore|nvidia-eglcore|GLX_nvidia|EGL_nvidia|gallium|vulkan_lvp)[^/ ]*|swrast_dri' \
        "$pid/maps" 2>/dev/null | sort -u | paste -sd' ')" || maps=""
      [[ -n "$maps" ]] || continue
      # Mapped is not drawing: a context opens the GPU's device.
      case "$maps" in
        *nvidia*)
          if [[ -n "$(find "$pid/fd" -lname '/dev/nvidia[0-9]*' 2>/dev/null | head -1)" ]]; then
            verdict="has NVIDIA's GL and the GPU open"
          else
            verdict="has NVIDIA's GL loaded but no GPU open, so no context"
          fi
          ;;
        *) verdict="draws in software" ;;
      esac
      [[ "$seen" != *" $comm:$verdict "* ]] || continue
      seen+="$comm:$verdict "
      log "GPU: $comm (pid ${pid##*/}) $verdict ($maps)"
    done
  done
}

# Field 6 of stat, counted after the ")" that ends a comm with spaces in it.
session_id() { local s; s="$(cat "$1")" && s="${s##*) }" && read -r _ _ _ s _ <<<"$s" && printf '%s' "$s"; }

# What the session can draw with: GLX and EGL on gamescope's Xwayland, and
# Vulkan on it and on gamescope's Wayland socket.
glx_check() {
  local wl="${GAMESCOPE_WAYLAND_DISPLAY:-gamescope-0}"
  sleep "${GOTG_STREAM_GLX_AFTER:-3}"
  if [[ -z "${DISPLAY:-}" ]]; then
    log "GLX: no X display in this session"
  else
    log "GLX on $DISPLAY: $(gl_probe "OpenGL renderer string: " glxinfo -B)"
    log "EGL on $DISPLAY: $(gl_probe "OpenGL core profile renderer: " eglinfo -B -p x11)"
    log "Vulkan on $DISPLAY: $(vk_probe -u WAYLAND_DISPLAY)"
  fi
  log "Vulkan on $wl: $(vk_probe -u DISPLAY WAYLAND_DISPLAY="$wl")"
}

# Which devices present to the surface vulkaninfo gets (env's arguments), or
# the devices it saw, or none: with its last error, the first is loader noise.
vk_probe() {
  local out found error
  out="$(timeout 20 env "$@" vulkaninfo 2>&1)" || true
  found="$(sed -nE 's/^GPU id : [0-9]+ \((.*)\) \[(.*)\]:$/\1 presents to \2/p' <<<"$out" | paste -sd';')" || found=""
  error="$(grep -iE 'error|cannot|failed' <<<"$out" | tail -1)" || error=""
  if [[ -n "$found" ]]; then
    echo "${found//;/; }"
  elif found="$(sed -nE 's/^[[:space:]]*deviceName[[:space:]]*= (.*)$/\1/p' <<<"$out" | sort -u | paste -sd,)" && [[ -n "$found" ]]; then
    echo "$found, presenting to nothing (${error:-no surface})"
  else
    echo "none (${error:-vulkaninfo said nothing})"
  fi
}

# The line after <key> in what a GL info tool prints, or none (its first complaint).
gl_probe() {
  local key="$1" out line
  shift
  out="$(timeout 20 "$@" 2>&1)" || true
  line="$(grep -m1 -F -- "$key" <<<"$out")" || line=""
  if [[ -n "$line" ]]; then
    echo "${line#*"$key"}"
  else
    echo "none ($(grep -m1 -iE 'missing|error|unable|failed|couldn' <<<"$out" || echo "$1 said nothing"))"
  fi
}

# Wolf SIGKILLs the group when the stream closes, so gotg play never pushed:
# the saves are on the PVC, pushed here before the token is revoked.
game_after() {
  local id="$1" key="$2" variant="$3" pid="$4" name="$5" dir status reason
  dir="$(session_dir)"
  while kill -0 "$pid" 2>/dev/null; do
    sleep "${GOTG_STREAM_WATCH:-1}"
  done
  session_reap "$name"
  # No run file: the app gave up before the game (and said why).
  if [[ ! -e "$dir/$name.run" ]]; then
    rm -rf "$dir/$name".*
    rm -f "$(busy_file "$name")"
    revoke "$name"
    return 0
  fi
  status="$(cat "$dir/$name.status" 2>/dev/null)" || status=""
  case "$status" in
    "")
      reason="the stream closed"
      game_push "$id" "$key" "$variant" "$dir/$name" "$reason" || reason+="; its saves could not be pushed"
      ;;
    0) reason="" ;;
    *)
      reason="$(cat "$dir/$name.status.reason" 2>/dev/null)" || reason=""
      if [[ -z "$reason" ]]; then
        # The menu's Exit stops the game (a non-zero status), and the kill
        # switch's own push may have been cut short.
        reason="the game exited with status $status"
        game_push "$id" "$key" "$variant" "$dir/$name" "the game exited" || reason+="; its saves could not be pushed"
      fi
      ;;
  esac
  request_state "$id" ended "$reason" >/dev/null || log "request $id: could not say it ended"
  rm -f "$(busy_file "$name")"
  games_list || log "could not list this pod's games"
  rm -rf "$dir/$name".*
  revoke "$name"
}

# The session's saves, with its own token, before that is revoked.
game_push() {
  local id="$1" key="$2" variant="$3" session="$4" why="$5"
  busy_says closing "$key" ": saving" >"$(busy_file "${session##*/}")"
  request_state "$id" playing "closing: $why, saving" >/dev/null || true
  if GOTG_CONFIG_DIR="$session.config" gotg saves push "$key" ${variant:+"$variant"} >&2; then
    log "request $id: pushed $key's saves after $why"
  else
    log "request $id: could not push $key's saves"
    return 1
  fi
}

# The browser client's end (src/bridge): pairs with this pod's Wolf over its
# socket, so nobody types a PIN, and offers browsers the node's address alone,
# plus GOTG_STREAM_EXTRA_ADDRESSES: there is no STUN, so a tailnet browser needs the tailnet IP.
bridge() {
  local state="${GOTG_BRIDGE_STATE:-/var/lib/gotg-bridge}"
  stream_user >/dev/null
  [[ -n "${GOTG_STREAM_ADDRESS:-}" ]] || die "no GOTG_STREAM_ADDRESS: the node's address for browsers"
  [[ -n "${GOTG_SERVICE_URL:-}" ]] || die "no GOTG_SERVICE_URL"
  local addresses="$GOTG_STREAM_ADDRESS${GOTG_STREAM_EXTRA_ADDRESSES:+,$GOTG_STREAM_EXTRA_ADDRESSES}"
  export_slot_ports
  mkdir -p "$state"
  export GOTG_BRIDGE_STATE="$state" GOTG_STREAM_HOST_NAME="${GOTG_STREAM_HOST_NAME:-cluster}"
  export GOTG_STREAM_HOST_TOKEN_FILE="${GOTG_STREAM_HOST_TOKEN_FILE:-/run/secrets/gotg-stream/token}"
  log "the browser's gate on TCP $GOTG_BRIDGE_GATE_PORT, WebRTC on UDP $GOTG_BRIDGE_UDP_PORTS at $addresses"
  exec "${GOTG_STREAM_BRIDGE:-$BRIDGE_BIN}" serve \
    --port "$GOTG_BRIDGE_GATE_PORT" --bridge-port "$GOTG_BRIDGE_PORT" --udp "$GOTG_BRIDGE_UDP_PORTS" \
    --address "$addresses" --host-port "$WOLF_HTTP_PORT" --wolf "$(wolf_socket)"
}

ready() { curl -fsS --max-time 5 -o /dev/null "http://127.0.0.1:$(stream_port)/serverinfo"; }

# Registered as the user, not the shared `stream` principal: this pod is one
# person's, and the registry shows a user's hosts to that user alone.
# A session's start or end is beaten at once: the registry refuses the owner's
# next game (409 "<host> is busy: …") while its busy is stale.
until_busy_changes() {
  local tick rounds i
  read -r rounds tick < <(awk -v s="$1" -v t="${GOTG_STREAM_BUSY_POLL:-1}" \
    'BEGIN { if (s < t) t = s; r = int(s / t); if (r * t < s) r++; print r, t }')
  for ((i = 0; i < rounds; i++)); do
    sleep "$tick" &
    wait $!
    [[ "$(busy_now)" == "$2" ]] || return 0
  done
}

# A v2 beat (§3): `protocol` and `platforms` let a client ask for one game here;
# `builds_on_play`, since `gotg play` here builds a game it lacks, unattended.
beat() {
  local name="${GOTG_STREAM_HOST_NAME:-cluster}" body seen busy games hash answer sent inbox_pid=""
  [[ -n "${GOTG_STREAM_ADDRESS:-}" ]] || die "no GOTG_STREAM_ADDRESS: the node's address for Moonlight"
  export_slot_ports
  # The platforms streamed on node3's GPU so far; the manifest widens it.
  local platforms
  platforms="$(tr -s ' ' '\n' <<<"${GOTG_STREAM_PLATFORMS:-n64 3ds}" | jq -nRc '[inputs | select(. != "")]')"
  trap 'api DELETE "/stream/hosts/$name" >/dev/null 2>&1 || true; [[ -z "$inbox_pid" ]] || kill "$inbox_pid" 2>/dev/null; exit 0' TERM INT
  # Logged on a change only: once registered, and again after any gap.
  local registered="" waiting=""
  while :; do
    seen="$(busy_now)" || seen=""
    busy="$(jq -Rr --argjson max "$BUSY_MAX" '.[:$max]' <<<"$seen")"
    # The games this pod has built, as the wolf container last listed them.
    games="$(jq -nRc '[inputs | select(. != "")]' 2>/dev/null <"$(shared_file games)")" || games=""
    hash=""
    [[ -z "$games" ]] || hash="$(jq -r '.[]' <<<"$games" | LC_ALL=C sort -u | sha256sum | cut -d" " -f1)"
    body="$(jq -nc --arg name "$name" --arg backend "$RUNNER" --arg address "$GOTG_STREAM_ADDRESS" \
      --argjson port "$WOLF_HTTP_PORT" --arg gpu "${GOTG_STREAM_GPU:-}" \
      --argjson capacity "${GOTG_STREAM_CAPACITY:-2}" --argjson gate "$GOTG_BRIDGE_GATE_PORT" \
      --argjson platforms "$platforms" --arg busy "$busy" --arg games_hash "$hash" \
      '{$name, $backend, $address, $port, $gpu, $capacity, $gate, protocol: 1, $platforms, $busy, $games_hash,
        builds_on_play: true}')"
    # Polled until Wolf answers, so a rolled pod is listed within seconds.
    if ! ready; then
      [[ -n "$waiting" ]] || log "Wolf is not answering on $(stream_port); not registering"
      registered="" waiting=1
      sleep "${GOTG_STREAM_READY_POLL:-2}" &
      wait $!
      continue
    fi
    waiting=""
    sent=0
    answer="$(api POST /stream/hosts "$body")" || sent=$?
    # A field the registry refuses must not take the host off its list.
    if [[ "$sent" == 2 && -n "$busy" ]]; then
      log "the registry refused the heartbeat's busy text ($busy); sent again without it"
      sent=0
      answer="$(api POST /stream/hosts "$(jq -c 'del(.busy)' <<<"$body")")" || sent=$?
    fi
    if [[ "$sent" != 0 ]]; then
      log "the registry missed a heartbeat"
      registered=""
    else
      if [[ -z "$registered" ]]; then
        log "registered $name ($GOTG_STREAM_ADDRESS:$(stream_port)) for $(stream_user)"
        registered=1
      fi
      # The list goes only when the registry's copy is not this one.
      if [[ "$(jq -r '.games // empty' <<<"$answer")" == stale ]] &&
        api PUT "/stream/hosts/$name/games" "$(jq -c '{games: .}' <<<"$games")" >/dev/null; then
        log "sent the registry this pod's $(jq length <<<"$games") games"
      fi
    fi
    # The inbox is the host's, so it is read once there is one.
    if [[ -n "$registered" && -z "$inbox_pid" ]]; then
      inbox "$name" &
      inbox_pid=$!
    fi
    # A missed beat is tried again soon, not a minute later (node3: a page found no host).
    if [[ -n "$registered" ]]; then until_busy_changes "${GOTG_STREAM_HEARTBEAT:-60}" "$seen"; else
      until_busy_changes "${GOTG_STREAM_RETRY:-5}" "$seen"
    fi
  done
}

# What reaches this host outside a stream (§3): a PIN completes the pairing
# through Wolf's socket; installs are not done here yet, and are told so.
inbox() {
  local name="$1" answer pin id failing=""
  while :; do
    if answer="$(API_MAX_TIME=40 api GET "/stream/hosts/$name/inbox?wait=${GOTG_STREAM_INBOX_WAIT:-25}" 2>/dev/null)"; then
      [[ -z "$failing" ]] || log "reading the inbox again"
      failing=""
      while IFS= read -r pin; do
        [[ -n "$pin" ]] || continue
        (pair "$pin") || log "a PIN from the inbox paired nobody"
      done < <(jq -r '.pair[]?.pin // empty' <<<"$answer")
      while IFS= read -r id; do
        [[ -n "$id" ]] || continue
        request_state "$id" refused "$name does not install games" >/dev/null || true
        log "request $id: refused an install"
      done < <(jq -r '.install[]?.id // empty' <<<"$answer")
    else
      [[ -n "$failing" ]] || log "could not read the inbox; trying again"
      failing=1
      sleep 4
    fi
    # A long-poll answers at once when something is there, and then waits.
    sleep "${GOTG_STREAM_INBOX_PAUSE:-1}"
  done
}

case "${1:-}" in
  -h | --help | "") usage ;;
  seed) seed "${2:-}" ;;
  wolf) wolf_run ;;
  session) session ;;
  sweep) sweep ;;
  revoke-after) revoke_after "${2:?}" "${3:?}" ;;
  game) game ;;
  game-run) shift; game_run "$@" ;;
  game-play) game_play ;;
  picker-play) picker_play ;;
  game-after) shift; game_after "$@" ;;
  gpu) gpu ;;
  gpu-witness) gpu_witness ;;
  games-list) games_list ;;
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
