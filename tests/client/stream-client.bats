#!/usr/bin/env bats
# `gotg stream play`: one game streamed from a host, through a stand-in Moonlight
# that plays the host's part on the real service.

bats_require_minimum_version 1.5.0

load helper

GAME=n64/usa.zelda

setup() {
  setup_env
  start_saves_service
  local code
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite dan-deck 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  export DAN_TOKEN
  DAN_TOKEN="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
  write_api_config "$DAN_TOKEN"
  GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin stream grant dan >/dev/null 2>&1

  # The game in the catalog, and its environment built here.
  export GOTG_ENV_DIR="$TEST_TMP/env" GOTG_DATA="$TEST_TMP/data"
  mkdir -p "$GOTG_ENV_DIR" "$GOTG_DATA"
  : >"$GOTG_ENV_DIR/n64.nix"
  echo '{}' >"$GOTG_DATA/overrides.json"
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  fake_env env-n64 '["saves/**"]'

  export GOTG_STREAM_SAVES_BIN="$TEST_TMP/saves" GOTG_MOONLIGHT="$TEST_TMP/moonlight"
  export GOTG_STREAM_RESOLUTION=1280x800 GOTG_STREAM_PAIR_WAIT=10 GOTG_STREAM_SETTLE=5 GOTG_MACHINE=desktop
  unset SteamVirtualGamepadInfo SDL_GAMECONTROLLER_IGNORE_DEVICES STREAM_GAMECONTROLLER_IGNORE_DEVICES GOTG_STREAM_PADS
  # No screen but what a test makes: a build host's own connected port reads as docked.
  unset GOTG_EXTERNAL_DISPLAY GOTG_STREAM_VSYNC
  export GOTG_SYS="$TEST_TMP/sys"
  # Where stream_hide_clones looks for a danstick socket: never the shared /tmp,
  # which another test (or the build host) may hold one in.
  export XDG_RUNTIME_DIR="$TEST_TMP/run"
  mkdir -p "$XDG_RUNTIME_DIR"
  export EVENTS="$TEST_TMP/events"
  : >"$EVENTS"
  # The client's overlay beside Moonlight, recorded rather than run.
  export GOTG_KILLSWITCH_BIN="$TEST_TMP/killswitch" GOTG_STREAM_CLONES_WAIT=2
  make_stub "$GOTG_KILLSWITCH_BIN" 'echo "overlay $*" >>"$EVENTS"'
  make_stub "$GOTG_STREAM_SAVES_BIN" 'echo "$*" >>"$EVENTS"' \
    'case "$2" in push) exit "${PUSH_RC:-0}" ;; pull) exit "${PULL_RC:-0}" ;; esac'
  # What Moonlight writes once the host has its certificate.
  cat >"$TEST_TMP/paired.conf" <<'EOF'
[General]
latestSupportedVersion-v1=6.1.0

[hosts]
1\hostname=desk
1\manualaddress=192.168.0.42
1\srvcert=@ByteArray(-----BEGIN CERTIFICATE-----\nMIIC\n-----END CERTIFICATE-----\n)
size=1
EOF
  fake_moonlight
  beat desk
}

teardown() {
  [[ -z "${ANSWER_PID:-}" ]] || kill "$ANSWER_PID" 2>/dev/null || true
  stop_saves_service
}

dan() { curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$@"; }

# A v2 host of dan's, beating now: [busy] [platforms json] [protocol].
# ADDRESSES (a JSON list) and PORT say where it is.
beat() {
  local name="$1" busy="${2:-}" platforms="${3:-[\"n64\"]}" protocol="${4:-1}"
  jq -nc --arg n "$name" --arg b "$busy" --argjson p "$platforms" --argjson v "$protocol" \
    --argjson a "${ADDRESSES:-[\"192.168.0.42\"]}" --argjson port "${PORT:-47989}" \
    '{name: $n, backend: "sunshine", address: $a[0], addresses: $a, port: $port, gpu: "", capacity: 1,
      protocol: $v, platforms: $p, busy: $b, games_hash: ""}' |
    dan -X POST -H 'Content-Type: application/json' --data-binary @- "$GOTG_SERVICE_URL/stream/hosts" >/dev/null
  dan -X PUT -H 'Content-Type: application/json' -d "{\"games\": [\"$GAME\"]}" \
    "$GOTG_SERVICE_URL/stream/hosts/$name/games" >/dev/null
}

conf() { printf '%s/stream/moonlight/Moonlight Game Streaming Project/Moonlight.conf' "$GOTG_CONFIG_DIR"; }

paired_conf() {
  mkdir -p "$(dirname "$(conf)")"
  cp "$TEST_TMP/paired.conf" "$(conf)"
}

# Moonlight, and the host behind it. `pair` reads the host's inbox, as the
# host's loop would, and holds the certificate once the PIN is there (never,
# with PAIR_NEVER); then it waits on its success dialog until it is closed.
# `stream` claims the request and plays it to $OUTCOME (ended, refused, none;
# broke fails once it has claimed),
# or says the host does not know it, once, with UNKNOWN_ONCE. `quit` ends the
# request QUIT_ENDS_AFTER seconds later, when set. A second
# `stream` resumes the request the first claimed, as Moonlight resumes a
# running app; OUTCOME=left leaves it playing, as a closed Moonlight does.
fake_moonlight() {
  make_stub "$GOTG_MOONLIGHT" 'echo "moonlight XDG_CONFIG_HOME=$XDG_CONFIG_HOME $*" >>"$EVENTS"' \
    'auth="Authorization: Bearer $DAN_TOKEN"; url="$GOTG_SERVICE_URL"' \
    'case "$1" in' \
    '  pair)' \
    '    trap "echo moonlight closed >>\"$EVENTS\"; exit 0" TERM' \
    '    inbox="$(curl -fsS -H "$auth" "$url/stream/hosts/desk/inbox?wait=0")"' \
    '    echo "inbox $(echo "$inbox" | jq -c .pair)" >>"$EVENTS"' \
    '    if [ -z "${PAIR_NEVER:-}" ] && [ "$(echo "$inbox" | jq -r ".pair[0].pin")" = "$4" ]; then' \
    '      conf="$XDG_CONFIG_HOME/Moonlight Game Streaming Project/Moonlight.conf"' \
    '      mkdir -p "$(dirname "$conf")"; a="${2%:*}"; a="${a#[}"; a="${a%]}"' \
    '      sed "s/^1\\\\manualaddress=.*/1\\\\manualaddress=$a/" "$TEST_TMP/paired.conf" >"$conf"' \
    '      echo "1\\manualport=${2##*:}" >>"$conf"' \
    '    fi' \
    '    while :; do sleep 0.1; done ;;' \
    '  stream)' \
    '    echo "moonlight hides ${STREAM_GAMECONTROLLER_IGNORE_DEVICES:-nothing}" >>"$EVENTS"' \
    '    echo "moonlight sees only ${STREAM_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT:-anything}; steam ignores ${SDL_GAMECONTROLLER_IGNORE_DEVICES-unset}" >>"$EVENTS"' \
    '    echo "moonlight env allow=${SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD-unset} steam=${SteamVirtualGamepadInfo-unset} hidapi=${SDL_JOYSTICK_HIDAPI-unset} udev_off=${SDL_JOYSTICK_DISABLE_UDEV-unset} seat_nodes=${GOTG_MOONLIGHT_SEAT_NODES-unset} unfocused=${SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS-unset} osk=${SDL_ENABLE_SCREEN_KEYBOARD-unset}" >>"$EVENTS"' \
    '    if [ -n "${UNKNOWN_ONCE:-}" ] && [ ! -e "$TEST_TMP/unknown-said" ]; then' \
    '      : >"$TEST_TMP/unknown-said"; echo "Computer desk has not been paired. Please open Moonlight to pair before streaming."; exit 1; fi' \
    '    [ "${OUTCOME:-ended}" != none ] || exit "${MOONLIGHT_RC:-0}"' \
    '    trap "echo moonlight quit >>\"$EVENTS\"; exit 0" TERM' \
    '    if [ -s "$TEST_TMP/claimed-id" ]; then id="$(cat "$TEST_TMP/claimed-id")"; echo "resumed" >>"$EVENTS"; else' \
    '    id="$(curl -fsS -H "$auth" -X POST -d "{\"host\": \"desk\"}" "$url/stream/requests/claim" | jq -r .id)"' \
    '    echo "$id" >"$TEST_TMP/claimed-id"' \
    '    echo "claimed $(curl -fsS -H "$auth" "$url/stream/requests/$id" | jq -r .game)" >>"$EVENTS"; fi' \
    '    [ "${OUTCOME:-ended}" != broke ] || { echo "Failed to start video stream"; exit 1; }' \
    '    shift 3; while [ $# -gt 0 ]; do case "$1" in --resolution) r="$2" ;; --fps) f="$2" ;; esac; shift; done' \
    '    echo "00:00:01 - SDL Info (0): Video stream is ${r}x${f} (format 0x100)"' \
    '    if [ "${OUTCOME:-ended}" = refused ]; then' \
    '      curl -fsS -H "$auth" -X POST -d "{\"state\": \"refused\", \"reason\": \"no N64 GPU support\"}" "$url/stream/requests/$id" >/dev/null; exit 0; fi' \
    '    curl -fsS -H "$auth" -X POST -d "{\"state\": \"playing\"}" "$url/stream/requests/$id" >/dev/null' \
    '    while [ -n "${HOLD:-}" ] && [ -e "$HOLD" ]; do sleep 0.1; done' \
    '    [ "${OUTCOME:-ended}" != left ] || exit 0' \
    '    curl -fsS -H "$auth" -X POST -d "{\"state\": \"ended\", \"reason\": \"the game exited; saves pushed\"}" "$url/stream/requests/$id" >/dev/null ;;' \
    '  quit) echo "moonlight quit $2" >>"$EVENTS"' \
    '    [ -z "${QUIT_ENDS_AFTER:-}" ] || { id="$(cat "$TEST_TMP/claimed-id")"' \
    '      (sleep "$QUIT_ENDS_AFTER"; curl -fsS -H "$auth" -X POST -d "{\"state\": \"ended\"}" "$url/stream/requests/$id" >/dev/null) & } ;;' \
    'esac'
}

last_line() { tail -n 1 <<<"$output"; }

# Something answering HTTP on 127.0.0.1 alone, as a host's Sunshine would; its port in PORT.
answer_on_loopback() {
  python3 -c 'import http.server as h
s = h.HTTPServer(("127.0.0.1", 0), h.BaseHTTPRequestHandler)
print(s.server_port, flush=True)
s.serve_forever()' >"$TEST_TMP/answer-port" 2>/dev/null &
  ANSWER_PID=$!
  wait_for 5 test -s "$TEST_TMP/answer-port"
  PORT="$(cat "$TEST_TMP/answer-port")"
  export PORT
}

@test "play pushes the saves, pairs through the inbox with no PIN typed, streams, then pulls" {
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  [ "$(last_line)" = "played $GAME on desk: the game exited; saves pushed" ]
  run cat "$EVENTS"
  [ "${lines[0]}" = "saves push env-n64" ]
  [[ "${lines[1]}" == "moonlight XDG_CONFIG_HOME=$GOTG_CONFIG_DIR/stream/moonlight pair 192.168.0.42:47989 --pin "[0-9][0-9][0-9][0-9] ]]
  [[ "${lines[2]}" == 'inbox [{"pin":"'*'","client":"'*'","user":"dan"'* ]]
  [ "${lines[3]}" = "moonlight closed" ]
  [ "${lines[4]}" = "moonlight XDG_CONFIG_HOME=$GOTG_CONFIG_DIR/stream/moonlight stream 192.168.0.42:47989 GOTG game --display-mode fullscreen --resolution 1280x800 --fps 60 --vsync --multi-controller --no-swap-gamepad-buttons --no-quit-after" ]
  [ "${lines[5]}" = "moonlight hides nothing" ]
  [ "${lines[6]}" = "moonlight sees only anything; steam ignores unset" ]
  [ "${lines[7]}" = "moonlight env allow=unset steam=unset hidapi=unset udev_off=unset seat_nodes=unset unfocused=unset osk=0" ]
  [ "${lines[8]}" = "claimed $GAME" ]
  [ "${lines[9]}" = "saves pull env-n64" ]
  [ "${#lines[@]}" -eq 10 ]
}

@test "a Moonlight that already holds the host's certificate is not paired again" {
  paired_conf
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  ! grep -q ' pair ' "$EVENTS"
}

@test "a host that does not take the PIN is exit 8, and nothing is streamed" {
  export PAIR_NEVER=1 GOTG_STREAM_PAIR_WAIT=1
  gotg stream play desk "$GAME"
  [ "$status" -eq 8 ]
  [ "$(last_line)" = "desk did not take the PIN: is it on, with its stream host running?" ]
  grep -qx 'moonlight closed' "$EVENTS"
  ! grep -q ' stream ' "$EVENTS"
}

@test "a second pairing within a minute of an unfinished one waits for it to lapse" {
  mkdir -p "$GOTG_STATE_DIR"
  date +%s >"$GOTG_STATE_DIR/stream-client-pairing"
  GOTG_STREAM_PAIR_COOLDOWN=4 gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  [[ "$stderr" =~ "waiting "[1-4]" s for the last pairing with desk to lapse" ]]
}

@test "a host that forgot this Moonlight is paired again, once, and the stream goes on" {
  paired_conf
  export UNKNOWN_ONCE=1
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  [ "$(grep -c ' stream ' "$EVENTS")" -eq 2 ]
  grep -q ' pair ' "$EVENTS"
}

@test "a busy host is exit 6 before anything is pushed or started" {
  beat desk "streaming n64/mario"
  gotg stream play desk "$GAME"
  [ "$status" -eq 6 ]
  [ "$(last_line)" = "desk is busy: streaming n64/mario" ]
  [ ! -s "$EVENTS" ]
}

@test "a locked host is exit 6 and says so" {
  beat desk locked
  gotg stream play desk "$GAME"
  [ "$status" -eq 6 ]
  [ "$(last_line)" = "desk is locked" ]
}

@test "a host that is not on is exit 4" {
  gotg stream play laptop "$GAME"
  [ "$status" -eq 4 ]
  [ "$(last_line)" = "laptop is not on: no machine of yours by that name is streaming" ]
}

@test "a host that cannot run the game is exit 5, with the reason" {
  beat desk "" '["gba"]'
  gotg stream play desk "$GAME"
  [ "$status" -eq 5 ]
  [ "$(last_line)" = "desk does not run n64" ]
  beat desk "" '["n64"]' 0
  gotg stream play desk "$GAME"
  [ "$status" -eq 5 ]
  [ "$(last_line)" = "desk runs an older GOTG: update desk" ]
  beat desk "" '["n64"]' 2
  gotg stream play desk "$GAME"
  [ "$(last_line)" = "desk runs a newer GOTG: update this machine" ]
}

@test "a game the host has not installed is exit 5" {
  dan -X PUT -H 'Content-Type: application/json' -d '{"games": []}' "$GOTG_SERVICE_URL/stream/hosts/desk/games" >/dev/null
  gotg stream play desk "$GAME"
  [ "$status" -eq 5 ]
  [ "$(last_line)" = "$GAME is not installed on desk" ]
}

@test "installed is per build: a mod's build is not the plain game, nor the plain game a mod's" {
  dan -X PUT -H 'Content-Type: application/json' -d "{\"games\": [\"$GAME.hd\"]}" \
    "$GOTG_SERVICE_URL/stream/hosts/desk/games" >/dev/null
  gotg stream play desk "$GAME"
  [ "$status" -eq 5 ]
  [ "$(last_line)" = "$GAME is not installed on desk" ]
  beat desk
  gotg stream play desk "$GAME" hd
  [ "$status" -eq 5 ]
  [ "$(last_line)" = "$GAME (hd) is not installed on desk" ]
}

@test "saves that did not go up are exit 7, and no request is made" {
  export PUSH_RC=1
  gotg stream play desk "$GAME"
  [ "$status" -eq 7 ]
  [[ "$(last_line)" == "this machine's saves of $GAME did not go up"* ]]
  ! grep -q moonlight "$EVENTS"
}

@test "a game not built here moves no saves" {
  rm -rf "$GOTG_ROOTS_DIR/env-n64"
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  ! grep -q '^saves' "$EVENTS"
}

@test "a request the host refuses is exit 9 with the host's reason" {
  export OUTCOME=refused
  gotg stream play desk "$GAME"
  [ "$status" -eq 9 ]
  [ "$(last_line)" = "desk refused $GAME: no N64 GPU support" ]
}

@test "a request the host never takes is exit 10, and is cancelled" {
  export OUTCOME=none
  gotg stream play desk "$GAME"
  [ "$status" -eq 10 ]
  [ "$(last_line)" = "desk never started $GAME: its \"GOTG game\" did not take the request" ]
  ! grep -q '^saves pull' "$EVENTS"
  # Cancelled: the next one is claimed, not this one.
  run dan -X POST -H 'Content-Type: application/json' -d '{"host": "desk"}' "$GOTG_SERVICE_URL/stream/requests/claim"
  [ "$status" -ne 0 ]
}

@test "a Moonlight that fails before the host takes it is exit 11, with its last line" {
  export OUTCOME=none MOONLIGHT_RC=1
  paired_conf
  gotg stream play desk "$GAME"
  [ "$status" -eq 11 ]
  [[ "$(last_line)" == "Moonlight could not stream from desk ("* ]]
}

@test "Moonlight failing after the host claimed the request is its failure, not a game played" {
  paired_conf
  OUTCOME=broke GOTG_STREAM_SETTLE=1 gotg stream play desk "$GAME"
  [ "$status" -eq 11 ]
  [ "$(last_line)" = "Moonlight could not stream from desk (Failed to start video stream)" ]
}

@test "saves that did not come back are exit 12" {
  export PULL_RC=1
  gotg stream play desk "$GAME"
  [ "$status" -eq 12 ]
  [ "$(last_line)" = "played $GAME on desk, but its saves did not come back here: gotg saves pull $GAME" ]
}

@test "a picker that gives up closes Moonlight, which quits the host's app; the saves still come back" {
  paired_conf
  export HOLD="$TEST_TMP/hold"
  : >"$HOLD"
  "$GOTG_BIN" stream play desk "$GAME" >"$TEST_TMP/out" 2>&1 3>&- &
  local pid=$!
  wait_for 10 grep -q '^claimed' "$EVENTS"
  kill -TERM "$pid"
  wait_for 5 grep -qx 'moonlight quit' "$EVENTS"
  rm -f "$HOLD"
  wait "$pid" || true
  grep -qx "saves pull env-n64" "$EVENTS"
}

@test "the stream is the size of the external display when one is on, else the panel" {
  unset GOTG_STREAM_RESOLUTION
  export GOTG_SYS="$TEST_TMP/sys"
  local drm="$GOTG_SYS/class/drm"
  mkdir -p "$drm/card0-eDP-1" "$drm/card0-DP-1"
  echo connected >"$drm/card0-eDP-1/status"
  printf '800x1280\n' >"$drm/card0-eDP-1/modes"
  echo disconnected >"$drm/card0-DP-1/status"
  printf '1920x1080\n1280x720\n' >"$drm/card0-DP-1/modes"
  paired_conf
  gotg stream play desk "$GAME"
  grep -q -- '--resolution 1280x800 ' "$EVENTS"
  echo connected >"$drm/card0-DP-1/status"
  gotg stream play desk "$GAME"
  grep -q -- '--resolution 1920x1080 ' "$EVENTS"
}

# A Deck: its DMI name, its portrait panel, and a dock's DP connector.
deck_here() {
  export GOTG_DMI_PRODUCT_FILE="$TEST_TMP/product_name" GOTG_SYS="$TEST_TMP/sys"
  echo "${1:-Galileo}" >"$GOTG_DMI_PRODUCT_FILE"
  local drm="$GOTG_SYS/class/drm"
  mkdir -p "$drm/card0-eDP-1" "$drm/card0-DP-1"
  echo connected >"$drm/card0-eDP-1/status"
  printf '800x1280\n' >"$drm/card0-eDP-1/modes"
  echo disconnected >"$drm/card0-DP-1/status"
  unset GOTG_MACHINE GOTG_EXTERNAL_DISPLAY GOTG_STREAM_PADS
}

@test "a Deck in hand sends the host one player; docked to a television, a player per pad" {
  deck_here
  paired_conf
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  grep -q -- '--no-multi-controller' "$EVENTS"
  : >"$EVENTS"
  echo connected >"$GOTG_SYS/class/drm/card0-DP-1/status"
  printf '1920x1080\n' >"$GOTG_SYS/class/drm/card0-DP-1/modes"
  gotg stream play desk "$GAME"
  grep -q -- ' --multi-controller' "$EVENTS"
  ! grep -q -- '--no-multi-controller' "$EVENTS"
}

@test "a desktop sends a player per pad, and GOTG_STREAM_PADS says otherwise" {
  deck_here "MS-7D25"
  paired_conf
  gotg stream play desk "$GAME"
  grep -q -- ' --multi-controller' "$EVENTS"
  : >"$EVENTS"
  GOTG_STREAM_PADS=one gotg stream play desk "$GAME"
  grep -q -- '--no-multi-controller' "$EVENTS"
}

@test "docked to a television, Moonlight streams without V-Sync" {
  deck_here
  paired_conf
  gotg stream play desk "$GAME"
  grep -q -- ' --vsync' "$EVENTS"
  : >"$EVENTS"
  echo connected >"$GOTG_SYS/class/drm/card0-DP-1/status"
  printf '1920x1080\n' >"$GOTG_SYS/class/drm/card0-DP-1/modes"
  gotg stream play desk "$GAME"
  grep -q -- ' --no-vsync --no-frame-pacing' "$EVENTS"
}

@test "Moonlight never swaps the face buttons, whatever its own settings say" {
  paired_conf
  gotg stream play desk "$GAME"
  grep -q -- '--no-swap-gamepad-buttons' "$EVENTS"
}

@test "under Steam Input, Moonlight never sees a danstick clone; elsewhere a 360 pad is a pad" {
  # GTA VI from a Deck: four "danstick Player N" (045e:028e) beside Steam's
  # five virtual pads, and the host seated three of them.
  paired_conf
  gotg stream play desk "$GAME"
  grep -qx 'moonlight hides nothing' "$EVENTS"
  : >"$EVENTS"
  SDL_GAMECONTROLLER_IGNORE_DEVICES=0x28de/0x1205 gotg stream play desk "$GAME"
  grep -qx 'moonlight hides 0x045e/0x028e' "$EVENTS"
  : >"$EVENTS"
  mkdir -p "$XDG_RUNTIME_DIR/danstick"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/danstick/danstick.sock"
  gotg stream play desk "$GAME"
  grep -qx 'moonlight hides 0x045e/0x028e' "$EVENTS"
}

@test "with danstick up, Moonlight sends its 360 clones alone, beside the client's overlay" {
  paired_conf
  mkdir -p "$XDG_RUNTIME_DIR/danstick"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/danstick/danstick.sock"
  # What the overlay's --stream-seats leaves behind: every clone a 360 pad.
  printf 'export SDL_GAMECONTROLLERCONFIG=%q\n' \
    "030000005e0400008e02000014010000,danstick Player 1,a:b0,platform:Linux,"$'\n'"030000005e0400008e02000014010000,danstick Player 2,a:b0,platform:Linux," \
    >"$XDG_RUNTIME_DIR/danstick/env.sh"
  SDL_GAMECONTROLLER_IGNORE_DEVICES=0x045e/0x028e,0x28de/0x1205 gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  grep -q "^overlay --pid [0-9]* --grace-ms [0-9]* --stream-seats 4 --platform n64" "$EVENTS"
  grep -qx 'moonlight hides nothing' "$EVENTS"
  # Steam's list names the clones' ids too; Moonlight is not handed it.
  grep -qx 'moonlight sees only 0x045e/0x028e; steam ignores unset' "$EVENTS"
  # The overlay first, so the clones are 360 pads by the time Moonlight looks.
  [ "$(grep -n '^overlay ' "$EVENTS" | cut -d: -f1)" -lt "$(grep -n '^moonlight hides' "$EVENTS" | head -1 | cut -d: -f1)" ]
}

# <eventN> <name> <vendor>: a node as sysfs describes it, and its /dev/input entry.
input_node() {
  mkdir -p "$GOTG_SYS/class/input/$1/device/id" "$GOTG_DEV_INPUT"
  printf '%s\n' "$2" >"$GOTG_SYS/class/input/$1/device/name"
  printf '%s\n' "$3" >"$GOTG_SYS/class/input/$1/device/id/vendor"
  : >"$GOTG_DEV_INPUT/$1"
}

@test "a docked Deck under Steam: Moonlight is shown the seated clones alone, each as its seat" {
  # 2026-12-21, GTA VI: Moonlight sent eleven pads; the host seated four nobody held.
  paired_conf
  export GOTG_DEV_INPUT="$TEST_TMP/dev-input" GOTG_BWRAP="$TEST_TMP/bwrap" GOTG_EXTERNAL_DISPLAY=1 GOTG_MACHINE=deck
  mkdir -p "$XDG_RUNTIME_DIR/danstick"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/danstick/danstick.sock"
  local n lines=""
  for n in 1 2 3 4; do
    lines+="030000005e0400008e02000014010000,danstick Player $n,a:b0,platform:Linux,"$'\n'
    input_node "event$((19 + n))" "danstick Player $n" 045e
  done
  printf 'export SDL_GAMECONTROLLERCONFIG=%q\n' "$lines" >"$XDG_RUNTIME_DIR/danstick/env.sh"
  # Steam's copy of each clone, of the Deck and of the 8BitDo; the 8BitDo itself.
  for n in 0 1 2 3 4 5; do input_node "event$((5 + n))" "Microsoft X-Box 360 pad $n" 28de; done
  input_node event30 "8BitDo Ultimate 2 Wireless" 2dc8
  # The client's overlay: the Deck seated, the 8BitDo not, and a seat file naming a raw pad
  # as a clone, which is never believed.
  make_stub "$GOTG_KILLSWITCH_BIN" 'echo "overlay $*" >>"$EVENTS"' \
    'printf "%s\n" "[{\"seat\":1,\"clone\":\"/dev/input/event20\",\"pad\":\"Microsoft X-Box 360 pad 0\"},{\"seat\":2,\"clone\":\"/dev/input/event30\",\"pad\":\"8BitDo\"}]" >"$GOTG_STREAM_SEATS_FILE"'
  # bwrap as Moonlight's view: what it binds, and the rest run as is.
  make_stub "$GOTG_BWRAP" '[ "$*" != "--dev-bind / / true" ] || exit 0' \
    'echo "bwrap $*" >>"$EVENTS"' \
    'while [ "$1" != -- ]; do shift; done; shift; exec "$@"'
  export HOLD="$TEST_TMP/hold"
  : >"$HOLD"
  SteamVirtualGamepadInfo=/tmp/steam-pads SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1 \
    SDL_GAMECONTROLLER_IGNORE_DEVICES=0x045e/0x028e,0x28de/0x1205,0x2dc8/0x310b \
    "$GOTG_BIN" stream play desk "$GAME" >"$TEST_TMP/out" 2>&1 3>&- &
  local pid=$!
  wait_for 10 grep -q 'gotg: sending' "$GOTG_STATE_DIR/stream-client.log"

  local pads="$XDG_RUNTIME_DIR/gotg/stream-pads"
  # One seated Deck is one pad: its clone, as seat 1's node, and nothing else.
  [ "$(ls "$pads/links")" = event9001 ]
  [ "$(readlink "$pads/links/event9001")" = "$pads/real/event20" ]
  grep -qx 'gotg: sending 1 pad(s): Microsoft X-Box 360 pad 0 as player 1' "$GOTG_STATE_DIR/stream-client.log"
  grep -q "seat 2's clone event30 is not one of danstick's" "$TEST_TMP/out"
  run "$GOTG_BIN" stream status
  [ "$status" -eq 0 ]
  [ "$output" = "pads       sending 1 pad(s): Microsoft X-Box 360 pad 0 as player 1" ]

  # Moonlight runs over those links, with none of Steam's ways round them.
  # It starts after the pads are sent, so a slow runner hasn't got there yet.
  wait_for 10 grep -qx 'moonlight env allow=unset steam=unset hidapi=0 udev_off=1 seat_nodes=9000 unfocused=1 osk=0' "$EVENTS"
  grep -qx "bwrap --die-with-parent --dev-bind / / --dev-bind $GOTG_DEV_INPUT $pads/real --bind $pads/links /dev/input -- $GOTG_MOONLIGHT stream .*" "$EVENTS"
  grep -qx 'moonlight env allow=unset steam=unset hidapi=0 udev_off=1 seat_nodes=9000 unfocused=1 osk=0' "$EVENTS"
  grep -qx 'moonlight sees only 0x045e/0x028e; steam ignores unset' "$EVENTS"

  # Seat 3 taken mid-stream: its link comes, as player 3; seat 1 leaving takes its own away.
  printf '%s\n' '[{"seat":3,"clone":"/dev/input/event22","pad":"8BitDo Ultimate 2 Wireless"}]' \
    >"$pads/seats.json.new"
  touch -d '+2 seconds' "$pads/seats.json.new"
  mv "$pads/seats.json.new" "$pads/seats.json"
  wait_for 5 grep -qx 'gotg: sending 1 pad(s): 8BitDo Ultimate 2 Wireless as player 3' "$GOTG_STATE_DIR/stream-client.log"
  [ "$(ls "$pads/links")" = event9003 ]

  rm -f "$HOLD"
  wait_for 20 eval '! kill -0 '"$pid"' 2>/dev/null'
}

@test "with no bwrap beside Moonlight, Steam's pads are still kept from it, and it says so" {
  paired_conf
  export GOTG_BWRAP="$TEST_TMP/no-bwrap"
  mkdir -p "$XDG_RUNTIME_DIR/danstick"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/danstick/danstick.sock"
  printf 'export SDL_GAMECONTROLLERCONFIG=%q\n' "030000005e0400008e02000014010000,danstick Player 1,a:b0,platform:Linux," \
    >"$XDG_RUNTIME_DIR/danstick/env.sh"
  SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD=1 SteamVirtualGamepadInfo=/tmp/steam-pads \
    run "$GOTG_BIN" stream play desk "$GAME"
  [ "$status" -eq 0 ]
  grep -qx 'moonlight env allow=unset steam=unset hidapi=0 udev_off=unset seat_nodes=unset unfocused=1 osk=0' "$EVENTS"
  [[ "$output" == *"no bwrap beside Moonlight"* ]]
  ! grep -q '^bwrap' "$EVENTS"
}

# The overlay's Exit as gotg-killswitch does it: SIGTERM, the grace (5 s
# unless told), then SIGKILL.
exiting_overlay() {
  make_stub "$GOTG_KILLSWITCH_BIN" 'echo "overlay $*" >>"$EVENTS"' \
    'pid=""; grace=5000; while [ $# -gt 0 ]; do case "$1" in --pid) pid="$2" ;; --grace-ms) grace="$2" ;; esac; shift; done' \
    'until [ -e "$TEST_TMP/exit" ]; do sleep 0.1; done' \
    'kill -TERM "$pid" 2>/dev/null' \
    'for ((t = 0; t < grace / 100; t++)); do kill -0 "$pid" 2>/dev/null || exit 0; sleep 0.1; done' \
    'echo "overlay killed $pid" >>"$EVENTS"; kill -KILL "$pid" 2>/dev/null'
}

@test "the overlay's Exit leaves stream play time to see the host end and pull the saves" {
  # It used to SIGKILL the script 5 s after its TERM, while it waited on the host.
  paired_conf
  mkdir -p "$XDG_RUNTIME_DIR/danstick"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/danstick/danstick.sock"
  exiting_overlay
  # The host ends the request 6 s after Moonlight's quit: its game's grace, then its push.
  export HOLD="$TEST_TMP/hold" GOTG_STREAM_SETTLE=15 QUIT_ENDS_AFTER=6
  : >"$HOLD"
  "$GOTG_BIN" stream play desk "$GAME" >"$TEST_TMP/out" 2>&1 3>&- &
  local pid=$!
  wait_for 10 grep -q '^claimed' "$EVENTS"
  : >"$TEST_TMP/exit"
  wait_for 30 eval '! kill -0 '"$pid"' 2>/dev/null'
  ! grep -q '^overlay killed' "$EVENTS"
  grep -qx "saves pull env-n64" "$EVENTS"
  grep -qx "played $GAME on desk" "$TEST_TMP/out"
}

@test "without danstick, no overlay is started beside Moonlight" {
  paired_conf
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  ! grep -q '^overlay ' "$EVENTS"
  grep -qx 'moonlight sees only anything; steam ignores unset' "$EVENTS"
}

@test "stream client builds the library's stream-client, and gotg update moves it" {
  export GOTG_LIBRARY="$TEST_TMP/library-flake" GOTG_NIX="$TEST_TMP/bin/nix"
  mkdir -p "$GOTG_LIBRARY" "$TEST_TMP/client/bin" "$TEST_TMP/client/share/gotg"
  make_stub "$TEST_TMP/client/bin/gotg-moonlight" true
  make_stub "$GOTG_NIX" 'echo "$*" >>"'"$TEST_TMP"'/nix.log"' \
    'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "'"$TEST_TMP"'/client" "$2"; shift; done'
  gotg stream client
  [ "$status" -eq 0 ]
  grep -qx "build $GOTG_LIBRARY#stream-client -o $GOTG_STATE_DIR/stream-client --max-jobs 2 --cores 4" "$TEST_TMP/nix.log"
  [ "$(readlink "$GOTG_STATE_DIR/stream-client")" = "$TEST_TMP/client" ]
  : >"$TEST_TMP/nix.log"
  load_client_libs
  stream_client_update_root "$GOTG_LIBRARY"
  grep -q "build $GOTG_LIBRARY#stream-client -o $GOTG_STATE_DIR/stream-client" "$TEST_TMP/nix.log"
}

@test "play builds Moonlight first when this machine has none" {
  unset GOTG_MOONLIGHT
  export GOTG_LIBRARY="$TEST_TMP/library-flake" GOTG_NIX="$TEST_TMP/bin/nix"
  mkdir -p "$GOTG_LIBRARY"
  make_stub "$GOTG_NIX" 'echo "$*" >>"'"$TEST_TMP"'/nix.log"; exit 1'
  gotg stream play desk "$GAME"
  [ "$status" -eq 11 ]
  grep -q "#stream-client" "$TEST_TMP/nix.log"
  ! grep -q '^saves' "$EVENTS"
}

@test "a host's first address that does not answer is passed over for the next that does" {
  answer_on_loopback
  ADDRESSES='["127.0.0.2", "127.0.0.1"]' beat desk
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"127.0.0.2:$PORT did not answer within 2 s"* ]]
  [[ "$stderr" == *"streaming from desk at 127.0.0.1:$PORT"* ]]
  grep -q " pair 127.0.0.1:$PORT " "$EVENTS"
  grep -q " stream 127.0.0.1:$PORT GOTG game " "$EVENTS"
}

@test "a host none of whose addresses answer is exit 13, naming each, and nothing is pushed or started" {
  answer_on_loopback
  kill "$ANSWER_PID"
  wait "$ANSWER_PID" 2>/dev/null || true
  ADDRESSES='["127.0.0.2", "127.0.0.3", "::1"]' beat desk
  gotg stream play desk "$GAME"
  [ "$status" -eq 13 ]
  [ "$(last_line)" = "desk did not answer at any of its addresses (127.0.0.2:$PORT, 127.0.0.3:$PORT, [::1]:$PORT): is it on, and is this machine on its network or tailnet?" ]
  [ ! -s "$EVENTS" ]
}

@test "a host paired through one address is not paired again when another answers" {
  answer_on_loopback
  paired_conf
  sed -i 's/^1\\manualaddress=.*/1\\manualaddress=127.0.0.2/' "$(conf)"
  echo "1\\manualport=$PORT" >>"$(conf)"
  ADDRESSES='["127.0.0.2", "127.0.0.1"]' beat desk
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  ! grep -q ' pair ' "$EVENTS"
  grep -q " stream 127.0.0.1:$PORT GOTG game " "$EVENTS"
}

@test "two hosts on one address are paired, and forgotten, apart by port" {
  # A cluster's slots: one node, ports 47989 + 1000n.
  load_client_libs
  mkdir -p "$(dirname "$(conf)")"
  printf '%s\n' '[hosts]' '1\hostname=slot0' '1\manualaddress=192.168.0.6' '1\manualport=47989' \
    '1\srvcert=@ByteArray(-----BEGIN CERTIFICATE-----\nA\n-----END CERTIFICATE-----\n)' \
    '2\hostname=slot1' '2\manualaddress=192.168.0.6' '2\manualport=48989' \
    '2\srvcert=@ByteArray(-----BEGIN CERTIFICATE-----\nB\n-----END CERTIFICATE-----\n)' 'size=2' >"$(conf)"
  stream_moonlight_paired 47989 192.168.0.6
  stream_moonlight_paired 48989 192.168.0.6
  ! stream_moonlight_paired 49989 192.168.0.6
  stream_moonlight_forget 48989 192.168.0.6
  ! stream_moonlight_paired 48989 192.168.0.6
  stream_moonlight_paired 47989 192.168.0.6
  # A conf with no port is Moonlight's default.
  sed -i '/^1\\manualport=/d' "$(conf)"
  stream_moonlight_paired 47989 192.168.0.6
}

@test "without XDG_RUNTIME_DIR the live stream directory is this user's own, not /tmp" {
  load_client_libs
  unset XDG_RUNTIME_DIR
  [ "$(stream_live_dir)" = "$GOTG_STATE_DIR/stream-live" ]
}

@test "a host with one address is streamed from untried, as before" {
  ADDRESSES='["127.0.0.2"]' PORT=47989 beat desk
  paired_conf
  sed -i 's/^1\\manualaddress=.*/1\\manualaddress=127.0.0.2/' "$(conf)"
  gotg stream play desk "$GAME"
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"did not answer"* ]]
  grep -q " stream 127.0.0.2:47989 GOTG game " "$EVENTS"
}

live() { printf '%s/gotg/stream' "$XDG_RUNTIME_DIR"; }
hold_of() { dan "$GOTG_SERVICE_URL/stream/requests/$(cat "$TEST_TMP/claimed-id")" | jq -r .hold_until; }
held_until() { [ "$(hold_of)" = "$1" ]; }
# <stream|stats> <jq path> <value>: what the overlay would read there now.
live_says() { [ "$(jq -r "$2" "$(live)/$1.json" 2>/dev/null)" = "$3" ]; }

@test "a change from the overlay reconnects Moonlight at it, the host holding the game, and is kept for this display" {
  paired_conf
  export HOLD="$TEST_TMP/hold" GOTG_EXTERNAL_DISPLAY=0
  : >"$HOLD"
  "$GOTG_BIN" stream play desk "$GAME" >"$TEST_TMP/out" 2>&1 3>&- &
  local pid=$!
  wait_for 10 grep -q '^claimed' "$EVENTS"
  wait_for 5 live_says stats .resolution 1280x800
  [ "$(jq -r '.presets.low.resolution' "$(live)/stream.json")" = 1152x720 ]
  echo '{"preset": "low", "fps": 30, "bitrate": 0}' >"$(live)/apply.json"
  wait_for 10 grep -q -- '--resolution 1152x720 --fps 30 --bitrate 10000 ' "$EVENTS"
  # The stub writes its argv first and `resumed` only after its trap and env lines.
  wait_for 10 grep -qx resumed "$EVENTS"
  grep -qx 'moonlight quit' "$EVENTS"
  # Back on screen, the host is let go of its hold.
  wait_for 5 live_says stream .reconnecting false
  wait_for 5 held_until 0
  live_says stream .auto false
  [ "$(jq -c .handheld "$GOTG_CONFIG_DIR/stream/client-settings.json")" = '{"preset":"low","fps":30,"bitrate":0}' ]
  rm -f "$HOLD"
  wait "$pid"
  ! grep -q -- '--quit-after' "$EVENTS"
  # Said outright: a quit-after left in Moonlight's own settings ended the host's game at the reconnect.
  [ -z "$(grep ' stream .* GOTG game ' "$EVENTS" | grep -v -- ' --no-quit-after$')" ]
  ! grep -q '^moonlight quit 192' "$EVENTS"
  [ ! -e "$(live)" ]
}

@test "an automatic step down reconnects for this stream and is not kept for the display" {
  paired_conf
  export HOLD="$TEST_TMP/hold" GOTG_EXTERNAL_DISPLAY=0
  : >"$HOLD"
  "$GOTG_BIN" stream play desk "$GAME" >"$TEST_TMP/out" 2>&1 3>&- &
  local pid=$!
  wait_for 10 grep -q '^claimed' "$EVENTS"
  wait_for 5 test -s "$(live)/stream.json"
  echo '{"preset": "low", "fps": 0, "bitrate": 0, "save": false}' >"$(live)/apply.json"
  wait_for 10 grep -q -- '--resolution 1152x720 --fps 60 --bitrate 10000 ' "$EVENTS"
  wait_for 5 live_says stream .preset low
  # Still Auto's to steer, back up when the stream is clean again.
  live_says stream .auto true
  [ ! -e "$GOTG_CONFIG_DIR/stream/client-settings.json" ]
  rm -f "$HOLD"
  wait "$pid"
}

@test "while Moonlight reconnects the host is asked to hold the game" {
  paired_conf
  export HOLD="$TEST_TMP/hold" GOTG_EXTERNAL_DISPLAY=0
  : >"$HOLD"
  # A Moonlight that never gets back on screen.
  "$GOTG_BIN" stream play desk "$GAME" >"$TEST_TMP/out" 2>&1 3>&- &
  local pid=$!
  wait_for 10 grep -q '^claimed' "$EVENTS"
  wait_for 5 test -s "$(live)/stream.json"
  sed -i 's/Video stream is/Video stream was/' "$GOTG_MOONLIGHT"
  echo '{"preset": "balanced", "fps": 0, "bitrate": 0}' >"$(live)/apply.json"
  wait_for 10 grep -qx resumed "$EVENTS"
  wait_for 5 live_says stream .reconnecting true
  (($(hold_of) > $(date +%s)))
  rm -f "$HOLD"
  wait "$pid"
}

@test "the next stream starts with what was kept for its display, the other display its own" {
  paired_conf
  unset GOTG_STREAM_RESOLUTION
  export GOTG_SYS="$TEST_TMP/sys"
  local drm="$GOTG_SYS/class/drm"
  mkdir -p "$drm/card0-eDP-1" "$drm/card0-DP-1"
  echo connected >"$drm/card0-eDP-1/status"
  printf '800x1280\n' >"$drm/card0-eDP-1/modes"
  echo connected >"$drm/card0-DP-1/status"
  printf '3840x2160\n' >"$drm/card0-DP-1/modes"
  mkdir -p "$GOTG_CONFIG_DIR/stream"
  echo '{"docked": {"preset": "sharp", "fps": 120, "bitrate": 0}, "handheld": {"preset": "low", "fps": 0, "bitrate": 5000}}' \
    >"$GOTG_CONFIG_DIR/stream/client-settings.json"
  gotg stream play desk "$GAME"
  grep -q -- '--resolution 2560x1440 --fps 120 --bitrate 40000 ' "$EVENTS"
  rm -f "$TEST_TMP/claimed-id"
  : >"$EVENTS"
  echo disconnected >"$drm/card0-DP-1/status"
  gotg stream play desk "$GAME"
  grep -q -- '--resolution 1152x720 --fps 60 --bitrate 5000 ' "$EVENTS"
  # --resolution still wins.
  rm -f "$TEST_TMP/claimed-id"
  : >"$EVENTS"
  gotg stream play desk "$GAME" --resolution 1920x1080
  grep -q -- '--resolution 1920x1080 --fps 60 --vsync --multi' "$EVENTS"
}

@test "a Moonlight closed with the game still on quits the host's app; one the game ended does not" {
  paired_conf
  OUTCOME=left gotg stream play desk "$GAME"
  grep -qx 'moonlight quit 192.168.0.42:47989' "$EVENTS"
  rm -f "$TEST_TMP/claimed-id"
  : >"$EVENTS"
  gotg stream play desk "$GAME"
  ! grep -q '^moonlight quit' "$EVENTS"
}
