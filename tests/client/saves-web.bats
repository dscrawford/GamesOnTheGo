#!/usr/bin/env bats
# The browser player's saves and this machine's, for a platform where both run
# one libretro core: the phone's Mother 3 save reaching the Deck, and back.

bats_require_minimum_version 1.5.0

load helper

WEB=env-web-gba-jpn_mother_3-english

setup() {
  setup_env
  start_saves_service
  write_api_config
  export GOTG_DEVICE_ID=aaaa1111
  fake_env env-gba '["saves/**"]'
  STATE="$GOTG_ENV_STATE_DIR/env-gba"
  ARES="$STATE/saves/Game Boy Advance"
  ROM="$TEST_TMP/mother3.gba"
  : >"$ROM"
  mkdir -p "$ARES"
  load_client_libs
}

teardown() {
  stop_saves_service
}

# A browser push, as play/app.js makes it: {"version":1,"files":{...}}.
phone_push() {
  local srm="$1" parent="${2:-}"
  jq -nc --rawfile s <(base64 -w0 "$srm") --rawfile t <(printf 'state' | base64 -w0) \
    '{version: 1, files: {"save.srm": $s, "state.bin": $t}}' >"$TEST_TMP/phone.json"
  curl -fsS -X PUT --data-binary "@$TEST_TMP/phone.json" -H "Authorization: Bearer test-token" \
    -H "X-Gotg-Parent: $parent" -H "X-Gotg-Device: phone" "$GOTG_SERVICE_URL/saves/$WEB" | jq -r .hash
}

phone_head() {
  curl -fsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/saves/$WEB"
}

pull() { (saves_tmp_init && saves_web_pull env-gba "$WEB"); }

# What RetroArch's wrapper runs before the game starts.
web_in() {
  python3 -I "$GOTG_ROOT/env/emulators/ares-srm.py" web-in gba "$ARES" "$ROM" "$STATE/retroarch/kept" "$STATE/web" "$WEB"
}

@test "the browser's attr is play_page's, and only for a platform with the same core" {
  run saves_web_attr gba jpn.mother_3 english
  [ "$output" = "$WEB" ]
  run saves_web_attr snes usa.super_metroid
  [ "$output" = env-web-snes-usa_super_metroid ]
  run saves_web_attr gba world.pokemon_emerald_version emerald_rogue
  [ "$output" = env-web-gba-world_pokemon_emerald_version-emerald-rogue ]
  run ! saves_web_attr n64 usa.super_mario_64
  run ! saves_web_attr gamecube usa.metroid_prime
}

@test "a save made in the browser lands in this machine's ares file" {
  head -c 65536 /dev/urandom >"$TEST_TMP/phone.srm"
  phone_push "$TEST_TMP/phone.srm"
  pull
  web_in
  cmp "$TEST_TMP/phone.srm" "$ARES/mother3.flash"
}

@test "a browser save older than this machine's is kept aside, not taken" {
  head -c 65536 /dev/urandom >"$TEST_TMP/phone.srm"
  phone_push "$TEST_TMP/phone.srm"
  head -c 65536 /dev/urandom >"$ARES/mother3.flash"
  cp "$ARES/mother3.flash" "$TEST_TMP/here.srm"
  touch -d '+1 hour' "$ARES/mother3.flash"
  pull
  run --separate-stderr web_in
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"newer than the browser's; keeping it"* ]]
  cmp "$TEST_TMP/here.srm" "$ARES/mother3.flash"
}

@test "the browser's save replaces an older one here, which is kept" {
  head -c 65536 /dev/urandom >"$ARES/mother3.flash"
  cp "$ARES/mother3.flash" "$TEST_TMP/here.srm"
  touch -d '-1 hour' "$ARES/mother3.flash"
  head -c 65536 /dev/urandom >"$TEST_TMP/phone.srm"
  phone_push "$TEST_TMP/phone.srm"
  pull
  web_in
  cmp "$TEST_TMP/phone.srm" "$ARES/mother3.flash"
  cmp "$TEST_TMP/here.srm" "$STATE"/retroarch/kept/mother3.flash.*
}

@test "a save made here reaches the browser on the next push, without a stale state" {
  web_in
  head -c 65536 /dev/urandom >"$ARES/mother3.flash"
  gotg saves push env-gba
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"$WEB: pushed for the browser"* ]]
  phone_head >"$TEST_TMP/head.json"
  jq -r '.files["save.srm"]' "$TEST_TMP/head.json" | base64 -d | cmp - "$ARES/mother3.flash"
  [ "$(jq -r '.files | keys | join(",")' "$TEST_TMP/head.json")" = save.srm ]

  # Nothing new here: nothing more for the browser either.
  gotg saves push env-gba
  [[ "$stderr" != *"pushed for the browser"* ]]
}

@test "a browser save this machine has not seen is never overwritten by a push" {
  web_in
  head -c 65536 /dev/urandom >"$TEST_TMP/phone.srm"
  phone_push "$TEST_TMP/phone.srm"
  head -c 65536 /dev/urandom >"$ARES/mother3.flash"
  gotg saves push env-gba
  [[ "$stderr" == *"the browser has a save this machine has not seen"* ]]
  phone_head | jq -r '.files["save.srm"]' | base64 -d | cmp - "$TEST_TMP/phone.srm"
}

@test "the round trip: taken from the browser, played here, back to the browser" {
  head -c 65536 /dev/urandom >"$TEST_TMP/phone.srm"
  parent="$(phone_push "$TEST_TMP/phone.srm")"
  pull
  web_in
  # Taken, so nothing to send back until the game writes.
  gotg saves push env-gba
  [[ "$stderr" != *"for the browser"* ]]
  head -c 65536 /dev/urandom >"$ARES/mother3.flash"
  gotg saves push env-gba
  [[ "$stderr" == *"$WEB: pushed for the browser"* ]]
  phone_head | jq -r '.files["save.srm"]' | base64 -d | cmp - "$ARES/mother3.flash"
  [ -n "$parent" ]
}
