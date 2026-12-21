#!/usr/bin/env bats
# The bash client as a consumer of the service's contract: a fixed script of
# commands against the real gotg-proxy, every request written down by a
# recording proxy (tests/contract/record_proxy.py) and held to
# tests/contract/transcripts/client.json. test_client_transcript.py then holds
# every route in it to a contract case, so the service cannot drop one unseen.
#
#   GOTG_UPDATE_TRANSCRIPT=1 bats tests/client/contract.bats    # after a deliberate change

bats_require_minimum_version 1.5.0

load helper

CONTRACT="$BATS_TEST_DIRNAME/../contract"

setup() {
  setup_env
  start_saves_service
  local code
  code="$(curl -fsS -X POST -H "Authorization: Bearer admin-token" -d '{"name": "alice-deck", "user": "alice"}' \
    "$GOTG_SERVICE_URL/admin/invites" | jq -r .code)"
  write_api_config "$(curl -fsS -X POST -d "{\"code\": \"$code\"}" "$GOTG_SERVICE_URL/claim" | jq -r .token)"

  export TRANSCRIPT="$TEST_TMP/transcript.jsonl"
  python3 "$CONTRACT/record_proxy.py" "$TRANSCRIPT" >"$TEST_TMP/proxy.port" &
  RECORDER_PID=$!
  until [[ -s "$TEST_TMP/proxy.port" ]]; do kill -0 "$RECORDER_PID" && sleep 0.05; done
  make_stub "$TEST_TMP/record-curl" "exec curl --noproxy '' --proxy http://127.0.0.1:$(cat "$TEST_TMP/proxy.port") \"\$@\""
  export GOTG_CURL="$TEST_TMP/record-curl"

  export GOTG_DEVICE_ID=aaaa1111 GOTG_NOW=2026-08-01T12:00:00Z
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  fake_env env-n64 '["saves/**"]'
  mkdir -p "$TEST_TMP/data" && echo '{}' >"$TEST_TMP/data/overrides.json"
  export GOTG_DATA="$TEST_TMP/data"
  mkdir -p "$GOTG_ENV_STATE_DIR/env-n64/saves"
  use_library
}

teardown() {
  kill "${RECORDER_PID:-}" 2>/dev/null || true
  stop_saves_service
}

@test "the client's requests are the transcript's" {
  printf 'one' >"$GOTG_ENV_STATE_DIR/env-n64/saves/a.sav"
  gotg saves push env-n64
  [ "$status" -eq 0 ]
  printf 'two' >"$GOTG_ENV_STATE_DIR/env-n64/saves/a.sav"
  gotg saves push env-n64
  [ "$status" -eq 0 ]
  gotg saves pull env-n64
  [ "$status" -eq 0 ]
  gotg played --json
  [ "$status" -eq 0 ]
  gotg machines
  [ "$status" -eq 0 ]

  # Distinct requests in a fixed order: the same script must give the same file on every run.
  jq -s 'unique_by([.method, .path, .query, .status]) | sort_by([.path, .method, .status])' "$TRANSCRIPT" \
    >"$TEST_TMP/client.json"
  if [[ -n "${GOTG_UPDATE_TRANSCRIPT:-}" ]]; then
    cp "$TEST_TMP/client.json" "$CONTRACT/transcripts/client.json"
  fi
  diff -u "$CONTRACT/transcripts/client.json" "$TEST_TMP/client.json"
}
