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
  # Where stream_hide_clones looks for a danstick socket: never the shared /tmp,
  # which another test (or the build host) may hold one in.
  export XDG_RUNTIME_DIR="$TEST_TMP/run"
  mkdir -p "$XDG_RUNTIME_DIR"
  export EVENTS="$TEST_TMP/events"
  : >"$EVENTS"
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
# `stream` claims the request and plays it to $OUTCOME (ended, refused, none),
# or says the host does not know it, once, with UNKNOWN_ONCE.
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
    '      sed "s/^1\\manualaddress=.*/1\\manualaddress=$a/" "$TEST_TMP/paired.conf" >"$conf"' \
    '    fi' \
    '    while :; do sleep 0.1; done ;;' \
    '  stream)' \
    '    case "$2" in 127.0.0.2:*) echo "Failed to connect to ${2%:*}: host unreachable"; exit 1 ;; esac' \
    '    echo "moonlight hides ${STREAM_GAMECONTROLLER_IGNORE_DEVICES:-nothing}" >>"$EVENTS"' \
    '    if [ -n "${UNKNOWN_ONCE:-}" ] && [ ! -e "$TEST_TMP/unknown-said" ]; then' \
    '      : >"$TEST_TMP/unknown-said"; echo "Computer desk has not been paired. Please open Moonlight to pair before streaming."; exit 1; fi' \
    '    [ "${OUTCOME:-ended}" != none ] || exit "${MOONLIGHT_RC:-0}"' \
    '    trap "echo moonlight quit >>\"$EVENTS\"; exit 0" TERM' \
    '    id="$(curl -fsS -H "$auth" -X POST -d "{\"host\": \"desk\"}" "$url/stream/requests/claim" | jq -r .id)"' \
    '    echo "claimed $(curl -fsS -H "$auth" "$url/stream/requests/$id" | jq -r .game)" >>"$EVENTS"' \
    '    if [ "${OUTCOME:-ended}" = refused ]; then' \
    '      curl -fsS -H "$auth" -X POST -d "{\"state\": \"refused\", \"reason\": \"no N64 GPU support\"}" "$url/stream/requests/$id" >/dev/null; exit 0; fi' \
    '    curl -fsS -H "$auth" -X POST -d "{\"state\": \"playing\"}" "$url/stream/requests/$id" >/dev/null' \
    '    while [ -n "${HOLD:-}" ] && [ -e "$HOLD" ]; do sleep 0.1; done' \
    '    curl -fsS -H "$auth" -X POST -d "{\"state\": \"ended\", \"reason\": \"the game exited; saves pushed\"}" "$url/stream/requests/$id" >/dev/null ;;' \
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


@test "capture" {
  answer_on_loopback
  ADDRESSES='["127.0.0.2", "127.0.0.1"]' beat desk
  paired_conf
  sed -i 's/^1\\manualaddress=.*/1\\manualaddress=127.0.0.2/' "$(conf)"
  out="$CAPTURE"
  {
    echo '$ gotg stream hosts'
    "$GOTG_BIN" stream hosts 2>&1 | sed "s/seen [0-9]*s ago/seen 1s ago/" | tr '\t' ' '
    echo
    echo '$ gotg stream play desk n64/usa.zelda'
    set +e
    "$GOTG_BIN" stream play desk "$GAME" 2>&1 | grep -v '^catalog updated'
    echo "[exit ${PIPESTATUS[0]}]"
    set -e
    echo
    echo "Moonlight was asked:"
    grep '^moonlight XDG' "$EVENTS" | sed 's/^moonlight XDG_CONFIG_HOME=[^ ]* /  moonlight /; s/ --display-mode.*//'
  } >"$out"
  sed -i "s/:$PORT/:47989/g" "$out"
}
