#!/usr/bin/env bats
# `gotg stream`: a machine registers itself as a Moonlight host, and lists what it can reach.

bats_require_minimum_version 1.5.0

load /workspace/GamesOnTheGo/tests/client/helper

setup() {
  setup_env
  start_saves_service
  # A person's own token, and the owner's stream grant for that person.
  local code
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite dan-pc 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  export DAN_TOKEN
  DAN_TOKEN="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
  write_api_config "$DAN_TOKEN"
  admin stream grant dan
  # Recorders for every tool `stream host` would really run.
  export GOTG_SYSTEMCTL="$TEST_TMP/systemctl" GOTG_IP="$TEST_TMP/ip" GOTG_LSPCI="$TEST_TMP/lspci"
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\n' "$TEST_TMP" >"$GOTG_SYSTEMCTL"
  printf '#!/bin/sh\necho "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.42 uid 1000"\n' >"$GOTG_IP"
  printf '#!/bin/sh\necho "01:00.0 VGA compatible controller: NVIDIA Corporation AD103 [GeForce RTX 4080]"\n' >"$GOTG_LSPCI"
  chmod +x "$GOTG_SYSTEMCTL" "$GOTG_IP" "$GOTG_LSPCI"
  fake_library
  export GOTG_SWAYMSG="$TEST_TMP/no-swaymsg" GOTG_UHID="$TEST_TMP/uhid"
  unset XDG_CURRENT_DESKTOP SWAYSOCK
}

# The library's stream backends, as a nix that records the build and links a
# tree of recorders where the root goes.
fake_library() {
  export GOTG_LIBRARY="$TEST_TMP/library-flake" GOTG_NIX="$TEST_TMP/bin/nix" BACKEND="$TEST_TMP/backend"
  export BRIDGE="$TEST_TMP/bridge"
  mkdir -p "$GOTG_LIBRARY" "$BACKEND/bin"
  # --dry-run answers as Nix does: Sunshine among what it would build when
  # NVENC_UNCACHED is set (the desktop, with only cache.nixos.org).
  make_stub "$GOTG_NIX" 'echo "$*" >>"'"$TEST_TMP"'/nix.log"' \
    'case "$*" in *--dry-run*)' \
    '  echo "these 2 derivations will be built:" >&2' \
    '  [ -z "${NVENC_UNCACHED:-}" ] || echo "  /nix/store/aaaa-sunshine-2026.914.233613.drv" >&2' \
    '  echo "  /nix/store/bbbb-gotg-stream-backend-2026.914.233613.drv" >&2' \
    '  [ -z "${NVENC_UNCACHED:-}" ] || echo "these 129 paths will be fetched (973.6 MiB download, 3.9 GiB unpacked):" >&2' \
    '  exit 0 ;; esac' \
    'to="'"$BACKEND"'"; case "$*" in *#gotg-stream-bridge*) to="'"$BRIDGE"'" ;; esac' \
    '[ "$to" != "'"$BRIDGE"'" ] || [ -z "${OLD_LIBRARY:-}" ] || {' \
    '  echo "error: flake does not provide attribute packages.x86_64-linux.gotg-stream-bridge" >&2; exit 1; }' \
    'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "$to" "$2"; shift; done'
  # No GPU but what a test gives it.
  export GOTG_SYS="$TEST_TMP/sys" GOTG_PROC="$TEST_TMP/proc"
  make_stub "$BACKEND/bin/sunshine" 'echo "$CONFIGURATION_DIRECTORY $*" >>"'"$TEST_TMP"'/sunshine.log"'
  make_stub "$BACKEND/bin/gotg-stream-session" 'true'
  make_stub "$BACKEND/bin/openssl" 'echo PUBKEY'
  fake_bridge
}

# gotg-stream-bridge: paired once $TEST_TMP/bridge-paired exists, down while
# bridge-down does. `pair --json` puts its own pairing among Sunshine's pending
# ones, says PIN 5172, and is paired once the fake Sunshine is given it.
fake_bridge() {
  export GOTG_STREAM_BRIDGE_WAIT=2
  : >"$TEST_TMP/bridge-paired"
  make_stub "$BRIDGE/bin/gotg-stream-bridge" 't="'"$TEST_TMP"'"; echo "$*" >>"$t/bridge.log"' \
    '[ ! -e "$t/bridge-down" ] || { echo "{\"paired\": false, \"error\": \"not running\"}"; exit 3; }' \
    '[ ! -e "$t/bridge-old" ] || [ "$1" != paired ] || { echo "error: invalid choice: paired" >&2; exit 2; }' \
    'case "$1" in' \
    '  paired) [ -e "$t/bridge-paired" ] && exit 0; exit 1 ;;' \
    '  pair) [ ! -e "$t/bridge-paired" ] || { echo "{\"paired\": true, \"already\": true}"; exit 0; }' \
    '    p="{\"id\": \"b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0\", \"name\": \"roth\"}"' \
    '    [ -z "${STRANGER:-}" ] || p="{\"id\": \"0123456789abcdef0123456789abcdef\", \"name\": \"steamdeck\"}, $p"' \
    '    echo "{\"pairings\": [$p]}" >"$t/bridge-pending"' \
    '    echo "{\"pin\": \"5172\"}"' \
    '    for _ in $(seq 50); do [ -e "$t/bridge-entered" ] && break; sleep 0.1; done' \
    '    rm -f "$t/bridge-pending"' \
    '    [ -e "$t/bridge-entered" ] || { echo "{\"paired\": false, \"error\": \"PinWrong\"}"; exit 1; }' \
    '    : >"$t/bridge-paired"; echo "{\"paired\": true}" ;;' \
    'esac'
}

# A bridge that has never paired, with GOTG's Sunshine answering its API.
unpaired_bridge() {
  fake_sunshine_api
  rm -f "$TEST_TMP/bridge-paired"
}

sunshine_dir() { printf '%s/stream/sunshine' "$GOTG_CONFIG_DIR"; }

# GOTG's Sunshine answering its API: GET /api/pin lists $PENDING, POST pairs
# when the PIN is 1234; every request is logged with its body.
fake_sunshine_api() {
  export GOTG_SUNSHINE_CURL="$TEST_TMP/sunshine-curl"
  make_stub "$GOTG_SUNSHINE_CURL" \
    'cfg="$(cat)"; body=""; method=GET; url=""' \
    'while [ $# -gt 0 ]; do case "$1" in -X) method="$2"; shift ;; --data-binary) body="$2"; shift ;; https://*) url="$1" ;; esac; shift; done' \
    'echo "$method $url $body $cfg" >>"'"$TEST_TMP"'/api.log"' \
    'case "$method $url" in' \
    '  "GET "*/api/pin) if [ -e "'"$TEST_TMP"'/bridge-pending" ]; then cat "'"$TEST_TMP"'/bridge-pending"; else printf "%s" "${PENDING:-{\"pairings\": []\}}"; fi ;;' \
    '  "POST "*/api/pin) case "$body" in' \
    '      *\"1234\"*) echo "{\"status\": true}" ;;' \
    '      *b0b0b0b0*\"5172\"*) if [ -e "'"$TEST_TMP"'/sunshine-stale" ]; then echo "{\"status\": false}"; else : >"'"$TEST_TMP"'/bridge-entered"; echo "{\"status\": true}"; fi ;;' \
    '      *) echo "{\"status\": false}" ;; esac ;;' \
    '  "GET "*/api/clients/list) echo "{\"named_certs\": [{\"name\": \"steamdeck\", \"uuid\": \"u1\"}]}" ;;' \
    '  "POST "*/api/apps/close) [ -z "${SESSION_PID:-}" ] || kill "$SESSION_PID"; echo "{\"status\": true}" ;;' \
    'esac'
  mkdir -p "$(sunshine_dir)/credentials"
  echo cert >"$(sunshine_dir)/credentials/cert.pem"
}

teardown() { stop_saves_service; }

admin() {
  GOTG_ADMIN_TOKEN="admin-token" "$GOTG_BIN" admin "$@"
}

hosts_json() {
  curl -fsS -H "Authorization: Bearer ${1:-$DAN_TOKEN}" "$GOTG_SERVICE_URL/stream/hosts"
}



# The owner's desktop: an RTX 3080 Ti, no lspci, the NVIDIA driver loaded.
nvidia_without_lspci() {
  make_stub "$GOTG_LSPCI" 'exit 127'
  mkdir -p "$GOTG_SYS/class/drm/card1/device" "$GOTG_PROC/driver/nvidia/gpus/0000:01:00.0"
  echo 0x10de >"$GOTG_SYS/class/drm/card1/device/vendor"
  printf 'Model: \t\t NVIDIA GeForce RTX 3080 Ti\nIRQ:   \t\t 180\n' \
    >"$GOTG_PROC/driver/nvidia/gpus/0000:01:00.0/information"
}








# A host that ran its backend from one build, before `host` gives it another.
running_on_old_build() {
  gotg stream host --name desk
  mkdir -p "$TEST_TMP/run"
  python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TEST_TMP/run/wayland-1"
  XDG_RUNTIME_DIR="$TEST_TMP/run" gotg stream run
  [ "$(cat "$GOTG_STATE_DIR/stream-running-root")" = "$BACKEND" ]
  cp -r "$BACKEND" "$TEST_TMP/backend-new"
  make_stub "$GOTG_NIX" 'to="'"$TEST_TMP"'/backend-new"; case "$*" in *#gotg-stream-bridge*) to="'"$BRIDGE"'" ;; esac' \
    'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "$to" "$2"; shift; done'
  make_stub "$GOTG_SYSTEMCTL" 'echo "$*" >>"'"$TEST_TMP"'/systemctl.log"' 'case "$*" in *is-active*) echo active ;; esac'
  : >"$TEST_TMP/systemctl.log"
}






# A live session $1 for the session launcher's --list, run by a real process
# ($SESSION_PID); with "game", a kill switch watching it ($KS_PID) that, on
# SIGUSR1, logs and ends the game as the real one does.
live_session() {
  sleep 300 &
  export SESSION_PID=$!
  make_stub "$BACKEND/bin/gotg-stream-session" \
    'case "$1" in --list) kill -0 '"$SESSION_PID"' 2>/dev/null && echo "{\"id\": \"'"$1"'\", \"pid\": '"$SESSION_PID"'}" ;;' \
    '  --sweep) echo sweep >>"'"$TEST_TMP"'/session.log" ;; esac; true'
  [[ "${2:-}" == game ]] || return 0
  bash -c 'trap "echo usr1 >>'"$TEST_TMP"'/ks.log; kill '"$SESSION_PID"'; exit 0" USR1; while :; do sleep 0.1; done' &
  export KS_PID=$!
  mkdir -p "$GOTG_PROC/$KS_PID" "$GOTG_PROC/$SESSION_PID"
  printf '/nix/store/x-gotg-killswitch/bin/gotg-killswitch\0--pid\0%s\0' "$SESSION_PID" >"$GOTG_PROC/$KS_PID/cmdline"
  printf 'HOME=/h\0GOTG_STREAM_SESSION=%s\0' "$1" >"$GOTG_PROC/$KS_PID/environ"
  printf 'gotg-ui\0' >"$GOTG_PROC/$SESSION_PID/cmdline"
}

gone() { ! kill -0 "$1" 2>/dev/null; }

# `run`'s watcher, beside a stand-in Sunshine, on the log Sunshine writes.
start_watcher() {
  sleep 300 &
  SUNSHINE_PID=$!
  load_client_libs
  stream_watch "$SUNSHINE_PID" 2>"$TEST_TMP/watch.err" &
  WATCH_PID=$!
  sleep 0.5
}
sunshine_says() { echo "[2026-12-17 22:05:20.000]: Info: $1" >>"$GOTG_STATE_DIR/stream-sunshine.log"; }
stop_watcher() {
  kill "$SUNSHINE_PID" 2>/dev/null || true
  wait_for 5 gone "$WATCH_PID" || true
}























# --- the browser bridge ----------------------------------------------------------














# --- a re-run keeps what was set ----------------------------------------------------




# --- whose host it is -----------------------------------------------------------------

# A second credential, for the user the website signs in as: what `--as` is given.
owner_api() {
  local code token
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite web-desktop --user web 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  token="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
  admin stream grant web
  export OWNER_API="$GOTG_CONFIG_DIR/stream-api.json" OWNER_TOKEN="$token"
  jq -n --arg url "$GOTG_SERVICE_URL" --arg token "$token" '{url: $url, token: $token}' >"$OWNER_API"
  chmod 600 "$OWNER_API"
}

names_for() { hosts_json "$1" | jq -c '[.hosts[] | select(.shared | not) | .name]'; }







# --- the stream's own screen (docs/streaming-per-game.md, §1) -----------------

# A sway that keeps its outputs in a file: DP-1 at the desk, focused, and
# headless outputs numbered from 3, so a name assumed rather than read back
# fails. NO_HEADLESS=1: create_output fails.
fake_sway() {
  export SWAY_DIR="$TEST_TMP/sway"
  mkdir -p "$SWAY_DIR"
  echo '[{"name": "DP-1", "active": true, "focused": true}]' >"$SWAY_DIR/outputs.json"
  echo 3 >"$SWAY_DIR/next"
  # A literal bash: the nix build sandbox has no /usr/bin/env.
  printf '#!%s\n' "$(command -v bash)" >"$GOTG_SWAYMSG"
  cat >>"$GOTG_SWAYMSG" <<'EOF'
echo "$*" >>"$SWAY_DIR/log"
st="$SWAY_DIR/outputs.json"
set_active() { jq --arg n "$1" --argjson a "$2" 'map(if .name == $n then .active = $a else . end)' "$st" >"$st.new" && mv "$st.new" "$st"; }
case "$*" in
  "-t get_outputs -r") cat "$st" ;;
  "-q create_output")
    [ -z "${NO_HEADLESS:-}" ] || exit 1
    n="$(cat "$SWAY_DIR/next")"; echo $((n + 1)) >"$SWAY_DIR/next"
    jq --arg n "HEADLESS-$n" '. + [{name: $n, active: false, focused: false}]' "$st" >"$st.new" && mv "$st.new" "$st" ;;
  "-q output "*" enable "*) set -- $2; set_active "$2" true ;;
  "-q output "*" disable") set -- $2; set_active "$2" false ;;
  "-q output "*" unplug")
    set -- $2
    jq --arg n "$2" 'map(select(.name != $n))' "$st" >"$st.new" && mv "$st.new" "$st" ;;
esac
EOF
  chmod +x "$GOTG_SWAYMSG"
}

sway_run() { WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock gotg "$@"; }





# A backend that `run` started, as the unit does, now active.
backend_running() {
  sway_run stream run
  make_stub "$GOTG_SYSTEMCTL" 'echo "$*" >>"'"$TEST_TMP"'/systemctl.log"' 'case "$*" in *is-active*) echo active ;; esac'
  : >"$TEST_TMP/systemctl.log"
}



say() { printf '$ %s\n' "$*" >>"$CAP"; }

@test "capture" {
  : >"$CAP"
  fake_sway
  # sway's own answer to a focus on an output it does not have.
  printf '%s\n' 'case "$*" in "focus output "*) jq -e --arg n "$3" "any(.[]; .name == \$n)" "$st" >/dev/null || { echo "Error: Unknown output $3" >&2; exit 2; } ;; esac' >>"$GOTG_SWAYMSG"
  # The owner's desk after 10:06: DP-2 and DP-3 switched off, gone from sway.
  echo '[{"name": "DP-1", "active": true, "focused": true}]' >"$SWAY_DIR/outputs.json"
  say "gotg stream host --name desktop --output DP-3      # what stream-host.json said"
  "$GOTG_BIN" stream host --name desktop --output DP-3 2>/dev/null
  say "gotg stream run                                     # the backend unit starting"
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream run 2>&1 | grep -v "^$" >>"$CAP" || true
  say "grep output_name sunshine.conf"
  grep output_name "$(sunshine_dir)/sunshine.conf" >>"$CAP" || echo "(none)" >>"$CAP"
  say "gotg stream prep                                    # Sunshine starting \"GOTG\" for the website"
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 "$GOTG_BIN" stream prep >>"$CAP" 2>&1 && echo "[exit 0]" >>"$CAP" || echo "[exit $?]" >>"$CAP"
  say "# what sway was asked"
  grep -vE '^-t get_outputs' "$SWAY_DIR/log" | awk '/HEADLESS-[0-9]+ disable pos/ { n++; if (n == 1) print; else if (n == 2) print "... (HEADLESS-2 to -16 likewise)"; next } { print }' | sed 's/^/  swaymsg /' >>"$CAP"
  if [ -n "${AFTER:-}" ]; then
    say "swaymsg output HEADLESS-3 unplug; gotg stream prep  # its own screen gone too"
    "$GOTG_SWAYMSG" -q "output HEADLESS-3 unplug"
    "$GOTG_BIN" stream prep >>"$CAP" 2>&1 && echo "[exit 0]" >>"$CAP" || echo "[exit $?]" >>"$CAP"
    say "gotg stream status | grep -E '^(screen|refused)'"
    "$GOTG_BIN" stream status 2>/dev/null | grep -E '^(screen|refused)' >>"$CAP" || true
  fi
}
