#!/usr/bin/env bats
bats_require_minimum_version 1.5.0
load helper
VODKA=env-xboxseries-world_grand_theft_auto_vi-vodka
LARP=env-xboxseries-world_grand_theft_auto_vi-larp
setup() {
  setup_env; start_saves_service; write_api_config
  export GOTG_DEVICE_ID=desktop GOTG_DEVICE_NAME=daniel-desktop GOTG_NOW=2026-12-15T20:47:56Z
  export GOTG_ENV_DIR="$TEST_TMP/env"; mkdir -p "$GOTG_ENV_DIR"; : >"$GOTG_ENV_DIR/xboxseries.nix"
  use_library
}
teardown() { stop_saves_service; }
say() {
  local prompt="$ gotg $*"
  run --separate-stderr "$GOTG_BIN" "$@"
  { printf '%s\n' "$prompt"; [[ -z "$stderr" ]] || printf '%s\n' "$stderr"; [[ -z "$output" ]] || printf '%s\n' "$output"; printf '[exit %s]\n\n' "$status"; } |
    sed "s|$TEST_TMP/state/env|~/.local/state/gotg/env|g" >>"$DEMO_OUT"
}
@test "demo" {
  local v="$GOTG_ENV_STATE_DIR/$VODKA" l="$GOTG_ENV_STATE_DIR/$LARP"
  if [[ "$DEMO_MODE" == before ]]; then
    fake_env "$VODKA" '["vodka-data/**"]'
    mkdir -p "$v/vodka-data/7952987A" "$v/vodka-data/temp"
    printf x >"$v/vodka-data/settings.ini"; printf x >"$v/vodka-data/crashes.log"; printf x >"$v/vodka-data/temp/crash-1.log"
  else
    fake_env "$VODKA" '["larp/data/*/saves/**"]'
    jq -n --arg n "$VODKA" --arg of "$LARP" '{version:1,name:$n,saves:["larp/data/*/saves/**"],settings:["larp/data/settings.ini","larp/data/larp/bindings.ini"],excludes:[],legacy:[],states:null,savesOf:$of}' >"$GOTG_ROOTS_DIR/$VODKA/share/gotg/saves.json"
    mkdir -p "$v/vodka-data/7952987A"
  fi
  mkdir -p "$l/larp/data/7952987A/saves/v3"
  printf save >"$l/larp/data/7952987A/saves/v3/0"; printf save >"$l/larp/data/7952987A/saves/v3/manifest"
  printf x >"$l/larp/data/settings.ini"
  : >"$DEMO_OUT"
  if [[ "$DEMO_MODE" == after ]]; then
    printf '# the hand-made link, as found on the desktop\n' >>"$DEMO_OUT"
    mkdir -p "$v/larp/data/7952987A"; ln -s "$l/larp/data/7952987A/saves" "$v/larp/data/7952987A/saves"
    jq '.savesOf=null|del(.savesOf)' "$GOTG_ROOTS_DIR/$VODKA/share/gotg/saves.json" >"$TEST_TMP/m" && cp "$TEST_TMP/m" "$GOTG_ROOTS_DIR/$VODKA/share/gotg/saves.json"
    say saves push "$VODKA"
    say saves status "$VODKA"
    rm "$v/larp/data/7952987A/saves"
    jq --arg of "$LARP" '.savesOf=$of' "$GOTG_ROOTS_DIR/$VODKA/share/gotg/saves.json" >"$TEST_TMP/m" && cp "$TEST_TMP/m" "$GOTG_ROOTS_DIR/$VODKA/share/gotg/saves.json"
    printf '# vodka with savesOf = larp: one save set, no link\n' >>"$DEMO_OUT"
    say saves push "$VODKA"
  else
    ln -s "$l/larp/data/7952987A/saves" "$v/vodka-data/7952987A/saves"
    say saves push "$VODKA"
    say saves status "$VODKA"
  fi
}
