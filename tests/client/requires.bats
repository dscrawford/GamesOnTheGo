#!/usr/bin/env bats
# An environment built from other catalog games (a ROM-combining mod): the
# client fetches them and tells the environment where they are.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR" "$TEST_TMP/data"
  : >"$GOTG_ENV_DIR/n64.nix"
  echo '{}' >"$TEST_TMP/data/overrides.json"
  export GOTG_DATA="$TEST_TMP/data"
  export GOTG_KILLSWITCH=0
  stub_nix

  add_game n64 "usa.mario_party_3.z64" "mp3 bytes" "Mario Party 3"
  add_game n64 "usa.mario_party_2.z64" "mp2 bytes" "Mario Party 2"
  ENV_STORE="$TEST_TMP/store/gotg-env-env-n64-combo"
  mkdir -p "$ENV_STORE/bin" "$ENV_STORE/share/gotg"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'echo "mp2 is at $GOTG_GAME_N64_USA_MARIO_PARTY_2"\n'
  } >"$ENV_STORE/bin/gotg-play"
  chmod +x "$ENV_STORE/bin/gotg-play"
  jq -n '{version: 1, name: "env-n64", saves: ["saves/**"], excludes: [], legacy: [], saveStates: false}' \
    >"$ENV_STORE/share/gotg/saves.json"
  jq -n '[{game: "n64/usa.mario_party_2", expect: "the US ROM"}]' >"$ENV_STORE/share/gotg/requires.json"
}

teardown() {
  stop_saves_service
}

spec() {
  local catalog
  catalog="$(curl -gfsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/catalog")"
  jq -n --argjson c "$catalog" --arg env "$ENV_STORE" --arg server "$GOTG_SERVICE_URL" \
    '{version: 1, server: $server, files_urls: [($c.files_url // empty)], attr: "env-n64",
      env: $env, variant: "combo", game: ($c.games[] | select(.id == "usa.mario_party_3")),
      requires: [$c.games[] | select(.id == "usa.mario_party_2")]}' >"$TEST_TMP/spec.json"
  printf '%s' "$TEST_TMP/spec.json"
}

@test "the variable names the game: platform and id, upper-cased" {
  load_client_libs
  [ "$(requires_var n64/usa.mario_party_2)" = GOTG_GAME_N64_USA_MARIO_PARTY_2 ]
}


@test "a required game is downloaded and its file handed to the environment" {
  gotg launch --spec "$(spec)"
  [ "$status" -eq 0 ]
  [[ "$output" == *"mp2 is at $GOTG_GAMES_DIR/n64/"*"usa.mario_party_2.z64"* ]]
  [ "$(head -c 9 "$GOTG_GAMES_DIR"/n64/*usa.mario_party_2*)" = "mp2 bytes" ]
}

@test "a required game that cannot be fetched stops the launch, naming it" {
  jq '.requires = []' "$(spec)" >"$TEST_TMP/spec2.json"
  rm -f "$SERVICE_LIBRARY_DIR/n64/usa.mario_party_2.z64"
  gotg launch --spec "$TEST_TMP/spec2.json"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"usa.mario_party_2"* ]]
}
