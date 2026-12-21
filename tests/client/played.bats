#!/usr/bin/env bats
# `gotg played`: this user's play history, as the service keeps it.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
}

teardown() { stop_saves_service; }

play() { curl -fsS -X POST -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/played/$1" >/dev/null; }

@test "played --json is the service's answer, newest first" {
  play n64/usa.zelda
  sleep 1.1 # lint: sleep-ok the service stamps plays to the second
  play snes/usa.super_metroid
  gotg played --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.played | map(.id) | join(" ")' <<<"$output")" = "usa.super_metroid usa.zelda" ]
}

@test "played without a service says how to get one" {
  rm -f "$GOTG_CONFIG_DIR/api.json"
  gotg played --json
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"gotg login"* ]]
}

@test "played asks for --json, the only answer it has" {
  gotg played
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"usage: gotg played"* ]]
}
