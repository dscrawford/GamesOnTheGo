#!/usr/bin/env bats
# `gotg machines`: an update on one machine offered to the others, through the service.

bats_require_minimum_version 1.5.0

load helper

OLD=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
NEW=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb

setup() {
  setup_env
  start_saves_service
  PC="$(claim dan-pc)" DECK="$(claim dan-deck)" BOB="$(claim bob-pc)"
  export PC DECK BOB
  # A library pinned at $OLD, and an `update self` that moves it to $NEW.
  export GOTG_LIBRARY="$TEST_TMP/library"
  mkdir -p "$GOTG_LIBRARY"
  pin "$OLD"
  export GOTG_MACHINES_GOTG="$TEST_TMP/gotg-self"
  make_stub "$GOTG_MACHINES_GOTG" \
    'echo "$*" >>"'"$TEST_TMP"'/self.log"' \
    '[ -z "${SELF_FAILS:-}" ] || { echo "error: could not build gotg and the picker from /lib" >&2; exit 1; }' \
    'jq ".nodes.gotg.locked.rev = \"'"$NEW"'\"" "$GOTG_LIBRARY/flake.lock" >"$GOTG_LIBRARY/l" && mv "$GOTG_LIBRARY/l" "$GOTG_LIBRARY/flake.lock"'
  export GOTG_STREAM_SESSION_BIN="$TEST_TMP/stream-session"
  make_stub "$GOTG_STREAM_SESSION_BIN" '[ -z "${STREAMING:-}" ] || echo session-1'
}

teardown() { stop_saves_service; }

claim() {
  local code
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite "$1" 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token
}

pin() {
  jq -n --arg rev "$1" '{nodes: {gotg: {locked: {rev: $rev}, original: {type: "github", owner: "o", repo: "r"}}}}' \
    >"$GOTG_LIBRARY/flake.lock"
}

as() {
  write_api_config "$1"
}

status_of() {
  as "$1"
  "$GOTG_BIN" machines --json | jq -r --arg n "$2" '.machines[] | select(.name == $n) | .status'
}

@test "a machine that synced is listed to the user's others, behind or current" {
  as "$DECK"
  gotg machines sync
  [ "$status" -eq 0 ]
  pin "$NEW"
  as "$PC"
  gotg machines sync
  gotg machines
  [ "$status" -eq 0 ]
  [[ "$output" == *"dan-deck"*"aaaaaaa"*"behind"* ]]
  [[ "$output" == *"dan-pc (this one)"*"bbbbbbb"*"current"* ]]
  as "$BOB"
  gotg machines
  [[ "$output" != *dan-* ]]
}

@test "an asked machine updates itself on its next sync, and the asker sees the revision" {
  as "$DECK"
  gotg machines sync
  pin "$NEW"
  as "$PC"
  gotg machines ask dan-deck
  [ "$status" -eq 0 ]
  [ "$(status_of "$PC" dan-deck)" = asked ]
  pin "$OLD"
  as "$DECK"
  gotg machines sync
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMP/self.log")" = "update self" ]
  [ "$(status_of "$PC" dan-deck)" = "updated to bbbbbbb" ]
  # Done once: the next tick does nothing.
  as "$DECK"
  gotg machines sync
  [ "$(wc -l <"$TEST_TMP/self.log")" -eq 1 ]
}

@test "never under a game: a running game holds the lock, and the machine says it is waiting" {
  as "$DECK"
  gotg machines sync
  as "$PC"
  gotg machines ask dan-deck
  mkdir -p "$GOTG_STATE_DIR/locks"
  # As the launcher holds it: an fd the game inherits across its exec.
  (
    exec 9>"$GOTG_STATE_DIR/locks/playing.lock"
    flock -s 9
    exec sleep 30
  ) &
  local game=$!
  wait_for 5 bash -c "! flock -x -n '$GOTG_STATE_DIR/locks/playing.lock' true"
  as "$DECK"
  gotg machines sync
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"waiting: in a game"* ]]
  [ ! -e "$TEST_TMP/self.log" ]
  [ "$(status_of "$PC" dan-deck)" = "waiting: in a game" ]
  kill "$game"
  wait "$game" 2>/dev/null || true
  as "$DECK"
  gotg machines sync
  [ "$(status_of "$PC" dan-deck)" = "updated to bbbbbbb" ]
}

@test "the lock a game takes is the one sync reads" {
  load_client_libs
  [ -z "$(machines_busy)" ]
  (
    machines_hold_playing
    [ "$(machines_busy)" = game ]
  )
  [ -z "$(machines_busy)" ]
}

@test "never under a stream it is hosting" {
  export GOTG_STREAM_FILE="$TEST_TMP/stream.json" STREAMING=1
  echo '{"name": "deck"}' >"$GOTG_STREAM_FILE"
  as "$DECK"
  gotg machines sync
  as "$PC"
  gotg machines ask dan-deck
  as "$DECK"
  gotg machines sync
  [ ! -e "$TEST_TMP/self.log" ]
  [ "$(status_of "$PC" dan-deck)" = "waiting: hosting a stream" ]
}

@test "a failed update says why, and is not tried again until asked again" {
  as "$DECK"
  gotg machines sync
  as "$PC"
  gotg machines ask dan-deck
  as "$DECK"
  SELF_FAILS=1 gotg machines sync
  [ "$status" -ne 0 ]
  [ "$(status_of "$PC" dan-deck)" = "failed: could not build gotg and the picker from /lib" ]
  as "$DECK"
  gotg machines sync
  [ "$(wc -l <"$TEST_TMP/self.log")" -eq 1 ]
}

@test "asking another user's machine is refused like asking none" {
  as "$BOB"
  gotg machines sync
  as "$PC"
  gotg machines ask bob-pc
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"HTTP 404"* ]]
}

@test "after an update, always asks every machine behind, and never asks none" {
  as "$DECK"
  gotg machines sync
  pin "$NEW"
  as "$PC"
  load_client_libs
  echo '{"update_others": "never"}' >"$GOTG_CONFIG_FILE"
  chmod 600 "$GOTG_CONFIG_FILE"
  machines_offer ask
  [ "$(status_of "$PC" dan-deck)" = behind ]
  machines_offer all
  [ "$(status_of "$PC" dan-deck)" = asked ]
}

@test "update_others: always asks without a terminal; asking is otherwise the default" {
  as "$DECK"
  gotg machines sync
  pin "$NEW"
  as "$PC"
  load_client_libs
  machines_offer ask </dev/null
  [ "$(status_of "$PC" dan-deck)" = behind ]
  echo '{"update_others": "always"}' >"$GOTG_CONFIG_FILE"
  chmod 600 "$GOTG_CONFIG_FILE"
  machines_offer ask </dev/null
  [ "$(status_of "$PC" dan-deck)" = asked ]
}

@test "enable writes a user timer that runs this client's sync, and starts it" {
  export GOTG_SYSTEMCTL="$TEST_TMP/systemctl" GOTG_SYSTEMD_USER_DIR="$TEST_TMP/units"
  make_stub "$GOTG_SYSTEMCTL" 'echo "$*" >>"'"$TEST_TMP"'/systemctl.log"'
  as "$DECK"
  gotg machines enable
  [ "$status" -eq 0 ]
  grep -q '^ExecStart=.* machines sync$' "$TEST_TMP/units/gotg-machines.service"
  grep -q '^OnUnitActiveSec=5min$' "$TEST_TMP/units/gotg-machines.timer"
  grep -q -- '--user enable --now gotg-machines.timer' "$TEST_TMP/systemctl.log"
  [ "$(status_of "$PC" dan-deck)" = current ] || [ "$(status_of "$PC" dan-deck)" = behind ]
}

@test "a cluster stream host reports itself as a machine everybody sees and nobody asks" {
  export GOTG_STREAM_FILE="$TEST_TMP/stream.json"
  jq -n '{name: "pod", backend: "wolf", address: "192.168.1.5", port: 47989, gpu: "x", capacity: 2}' >"$GOTG_STREAM_FILE"
  as stream-token
  load_client_libs
  stream_post_once
  [ "$(status_of "$PC" pod)" = "moves with its image" ]
  as "$PC"
  gotg machines ask pod
  [ "$status" -ne 0 ]
}
