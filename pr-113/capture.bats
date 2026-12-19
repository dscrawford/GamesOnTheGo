#!/usr/bin/env bats
# `gotg stream play`: one game streamed from a host, through a stand-in Moonlight
# that plays the host's part on the real service.

bats_require_minimum_version 1.5.0

load /workspace/GamesOnTheGo/tests/client/helper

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
  export GOTG_STREAM_RESOLUTION=1280x800 GOTG_STREAM_PAIR_WAIT=10 GOTG_STREAM_SETTLE=5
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

teardown() { stop_saves_service; }

dan() { curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$@"; }

# A v2 host of dan's, beating now: [busy] [platforms json] [protocol].
beat() {
  local name="$1" busy="${2:-}" platforms="${3:-[\"n64\"]}" protocol="${4:-1}"
  jq -nc --arg n "$name" --arg b "$busy" --argjson p "$platforms" --argjson v "$protocol" \
    '{name: $n, backend: "sunshine", address: "192.168.0.42", port: 47989, gpu: "", capacity: 1,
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
    '      mkdir -p "$(dirname "$conf")"; cp "$TEST_TMP/paired.conf" "$conf"' \
    '    fi' \
    '    while :; do sleep 0.1; done ;;' \
    '  stream)' \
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

cap() { local name="$1"; shift; { printf '$ gotg %s\n' "$*"; script -qec "$(printf "%q " "$GOTG_BIN" "$@")" /dev/null | tr -d "\r" | sed "s/\x1b\[[0-9;]*m//g"; printf '[exit %s]\n' "${PIPESTATUS[0]}"; } >"$OUT/$name.txt"; cp "$EVENTS" "$OUT/$name.events"; }

@test "before" {
  GOTG_BIN=/workspace/viz/master/src/client/bin/gotg cap before stream play desk "$GAME"
}
@test "after ok" { cap after-ok stream play desk "$GAME"; }
@test "after busy" { beat desk "streaming n64/mario"; cap after-busy stream play desk "$GAME"; }
@test "after refused" { paired_conf; OUTCOME=refused cap after-refused stream play desk "$GAME"; }
