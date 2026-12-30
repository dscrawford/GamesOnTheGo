#!/usr/bin/env bats
# `gotg star`: the build a launch naming none runs, kept by the service with a
# copy here that a launch without the network still reads (docs/builds.md).

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/n64.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.rando.nix"
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
}

teardown() { stop_saves_service; }

there() { curl -fsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/stars" | jq -c '[.stars[] | [.id, .variant]]'; }

@test "a star reaches the service and the copy here" {
  gotg star usa.zelda rando
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"starred: Zelda (rando)"* ]]
  [ "$(there)" = '[["usa.zelda","rando"]]' ]
  [ "$(jq -c '[.stars, .unsent]' "$GOTG_STATE_DIR/stars.json")" = '[{"n64/usa.zelda":"rando"},{}]' ]
  gotg star usa.zelda
  [ "$output" = rando ]
}

@test "unstar takes it off both" {
  gotg star usa.zelda rando
  gotg unstar usa.zelda
  [ "$status" -eq 0 ]
  [ "$(there)" = '[]' ]
  gotg star usa.zelda
  [ "$output" = none ]
}

@test "a star set elsewhere arrives with star --json" {
  curl -fsS -X PUT -H "Authorization: Bearer test-token" -H 'Content-Type: application/json' \
    --data '{"variant": ""}' "$GOTG_SERVICE_URL/stars/n64/usa.zelda" >/dev/null
  gotg star --json
  [ "$status" -eq 0 ]
  [ "$output" = '{"n64/usa.zelda":""}' ]
  gotg star usa.zelda
  [ "$output" = plain ]
}

@test "a star made without the service waits here and goes when it answers again" {
  stop_saves_service
  gotg star usa.zelda rando
  [ "$status" -eq 0 ]
  [ "$(jq -c '.unsent' "$GOTG_STATE_DIR/stars.json")" = '{"n64/usa.zelda":"rando"}' ]
  start_saves_service
  write_api_config
  gotg star --json
  [ "$output" = '{"n64/usa.zelda":"rando"}' ]
  [ "$(jq -c '.unsent' "$GOTG_STATE_DIR/stars.json")" = '{}' ]
  [ "$(there)" = '[["usa.zelda","rando"]]' ]
}

@test "an unstar made offline is not undone by the service's older answer" {
  gotg star usa.zelda rando
  stop_saves_service
  gotg unstar usa.zelda
  start_saves_service
  write_api_config
  gotg star --json
  [ "$output" = '{}' ]
  [ "$(there)" = '[]' ]
}
