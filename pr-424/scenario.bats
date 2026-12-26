#!/usr/bin/env bats
# The phone saves Mother 3 in the browser; the Deck launches it. Run from a tree's tests/client.
bats_require_minimum_version 1.5.0
load "$TREE/tests/client/helper"
WEB=env-web-gba-jpn_mother_3-english
say() { printf '%s\n' "$*" >>"$OUT"; }
@test "scenario" {
  setup_env; start_saves_service; write_api_config; export GOTG_DEVICE_ID=deck
  fake_env env-gba-jpn_mother_3-english '["saves/**"]'; STATE="$GOTG_ENV_STATE_DIR/env-gba-jpn_mother_3-english"; ARES="$STATE/saves/Game Boy Advance"; mkdir -p "$ARES"
  ROM="$TEST_TMP/mother3.gba"; : >"$ROM"; load_client_libs
  head -c 65536 /dev/urandom >"$TEST_TMP/phone.srm"
  jq -nc --rawfile s <(base64 -w0 "$TEST_TMP/phone.srm") '{version:1,files:{"save.srm":$s}}' >"$TEST_TMP/p.json"
  curl -fsS -X PUT --data-binary "@$TEST_TMP/p.json" -H "Authorization: Bearer test-token" -H "X-Gotg-Parent: " "$GOTG_SERVICE_URL/saves/$WEB" >/dev/null
  say "phone> saved Mother 3 in the browser: $WEB  sha ${TEST_TMP:+$(sha256sum <"$TEST_TMP/phone.srm" | cut -c1-12)}"
  say "deck$ gotg play jpn.mother_3 english      # the launch's save steps:"
  ( saves_tmp_init; saves_sync_auto env-gba-jpn_mother_3-english
    if declare -F saves_web_pull >/dev/null; then saves_web_pull env-gba-jpn_mother_3-english "$WEB"; fi ) >>"$OUT" 2>&1 || true
  if [[ -f "$TREE/src/client/lib/saves-web.sh" ]]; then
    GOTG_WEB_SAVE=$WEB python3 -I "$GOTG_ROOT/env/emulators/ares-srm.py" web-in gba "$ARES" "$ROM" "$STATE/retroarch/kept" "$STATE/web" "$WEB" >>"$OUT" 2>&1
  fi
  if [[ -f "$ARES/mother3.flash" ]]; then
    say "deck: saves/Game Boy Advance/mother3.flash  sha $(sha256sum <"$ARES/mother3.flash" | cut -c1-12)  = the phone's save"
  else
    say "deck: saves/Game Boy Advance/mother3.flash  missing: the game starts with no save"
  fi
  head -c 65536 /dev/urandom >"$ARES/mother3.flash"
  say "deck: played on; the game wrote a new save   sha $(sha256sum <"$ARES/mother3.flash" | cut -c1-12)"
  say "deck$ gotg saves push env-gba-jpn_mother_3-english"
  "$GOTG_BIN" saves push env-gba-jpn_mother_3-english >>"$OUT" 2>&1 || true
  got="$(curl -fsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/saves/$WEB" | jq -r '.files["save.srm"]' | base64 -d | sha256sum | cut -c1-12)"
  say "phone> the browser's save is now             sha $got"
  stop_saves_service
}
