#!/usr/bin/env bats
# A save set that cannot be pushed is said, never skipped: symlinks a saves
# glob crosses, a set holding only settings, and two variants sharing one save
# set the supported way (savesOf) rather than through a link.

bats_require_minimum_version 1.5.0

load helper

VODKA=env-n64-usa_zelda-vodka
LARP=env-n64-usa_zelda-larp

setup() {
  setup_env
  start_saves_service
  write_api_config

  export GOTG_DEVICE_ID=aaaa1111
  export GOTG_NOW=2026-12-15T20:47:56Z
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/n64"
  : >"$GOTG_ENV_DIR/n64.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.larp.nix"
  : >"$GOTG_ENV_DIR/games/n64/usa.zelda.vodka.nix"
  use_library
}

teardown() {
  [[ -z "${FOLLOWED:-}" ]] || kill "$FOLLOWED" 2>/dev/null || true
  stop_saves_service
}

# A built environment's manifest, as lib.nix writes it.
fake_env_full() {
  local attr="$1" saves="$2" settings="${3:-[]}" savesOf="${4:-}"
  fake_env "$attr" "$saves"
  jq -n --arg name "$attr" --argjson saves "$saves" --argjson settings "$settings" \
    --arg of "$savesOf" \
    '{version: 1, name: $name, saves: $saves, settings: $settings, excludes: [],
      legacy: [], states: null} + (if $of != "" then {savesOf: $of} else {} end)' \
    >"$GOTG_ROOTS_DIR/$attr/share/gotg/saves.json"
}

state_of() { printf '%s/%s' "$GOTG_ENV_STATE_DIR" "$1"; }

remote_generation() {
  local meta
  meta="$(curl -gfsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/saves/$1/meta" 2>/dev/null)" ||
    meta='{"generation": 0}'
  jq -r '.generation' <<<"$meta"
}

# What bit: vodka-data/** over a saves directory that was a link into larp's
# state. ** never entered it; settings and logs went up, the save did not.
vodka_behind_a_link() {
  fake_env_full "$VODKA" '["vodka-data/**"]'
  local vodka larp
  vodka="$(state_of "$VODKA")"
  larp="$(state_of "$LARP")"
  mkdir -p "$vodka/vodka-data/7952987A" "$larp/larp/data/7952987A/saves/v3"
  printf 'x' >"$vodka/vodka-data/settings.ini"
  printf 'crash' >"$vodka/vodka-data/crashes.log"
  printf 'save' >"$larp/larp/data/7952987A/saves/v3/0"
  ln -s "$larp/larp/data/7952987A/saves" "$vodka/vodka-data/7952987A/saves"
}

@test "a push refuses a saves directory that is a symlink, naming it" {
  vodka_behind_a_link
  gotg saves push "$VODKA"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"vodka-data/7952987A/saves -> "*"larp/data/7952987A/saves"* ]]
  [[ "$stderr" == *"Nothing was pushed"* ]]
  [ "$(remote_generation "$VODKA")" = 0 ]
}

@test "status names the symlink and fails" {
  vodka_behind_a_link
  gotg saves status "$VODKA"
  [ "$status" -ne 0 ]
  [[ "$output" == *"refused"*"vodka-data/7952987A/saves is a symlink"* ]]
}

@test "check --json lists the symlink" {
  vodka_behind_a_link
  gotg saves check "$VODKA" --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.here.links[0]' <<<"$output")" = "vodka-data/7952987A/saves" ]
}

@test "sync fails on the symlink, and pulls nothing through it" {
  vodka_behind_a_link
  gotg saves sync "$VODKA"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"vodka-data/7952987A/saves -> "* ]]
  [ "$(remote_generation "$VODKA")" = 0 ]
}

@test "the watcher says the symlink and exits failed" {
  vodka_behind_a_link
  export GOTG_SAVES_WATCH_POLL_MS=100 GOTG_SAVES_WATCH_QUIET_MS=300
  sleep 0.01 &
  local gone=$!
  wait "$gone"
  run --separate-stderr timeout 30 "$GOTG_BIN" saves watch "$VODKA" --follow "$gone"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"vodka-data/7952987A/saves -> "* ]]
  [ "$(remote_generation "$VODKA")" = 0 ]
}

@test "a matched save that is itself a symlink is refused" {
  fake_env_full env-n64 '["saves/**"]'
  local state
  state="$(state_of env-n64)"
  mkdir -p "$state/saves"
  printf 'real' >"$TEST_TMP/elsewhere.ram"
  ln -s "$TEST_TMP/elsewhere.ram" "$state/saves/zelda.ram"
  gotg saves push env-n64
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"saves/zelda.ram -> "* ]]
}

@test "a symlink on the way to a glob's root is refused" {
  fake_env_full env-n64 '["data/ares/saves/**"]'
  local state
  state="$(state_of env-n64)"
  mkdir -p "$state/data" "$TEST_TMP/ares/saves"
  printf 'real' >"$TEST_TMP/ares/saves/zelda.ram"
  ln -s "$TEST_TMP/ares" "$state/data/ares"
  gotg saves push env-n64
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"data/ares -> "* ]]
}

@test "a symlink no glob can reach does not stop a push" {
  fake_env_full env-n64 '["coop/*/Save/**"]'
  local state
  state="$(state_of env-n64)"
  mkdir -p "$state/coop/p1/Save" "$state/coop/p1/tex-real"
  printf 'save' >"$state/coop/p1/Save/file1"
  ln -s "$state/coop/p1/tex-real" "$state/coop/p1/tex"
  gotg saves push env-n64
  [ "$status" -eq 0 ]
  [ "$(remote_generation env-n64)" = 1 ]
}

# What bit: Wind Waker HD's split copies kept fontconfig's cache under
# coop/p*/user/cache, whose files are links; the 2-player push was refused.
@test "links under an excluded cache do not stop a push, and are not bundled" {
  fake_env env-wwhd-2p '["coop/**"]' '["coop/*/user/states/**", "coop/*/user/cache/**"]'
  local state
  state="$(state_of env-wwhd-2p)"
  mkdir -p "$state/coop/p1/save" "$state/coop/p1/user/cache/fontconfig" "$state/coop/p2/user/cache/fontconfig"
  printf 'quest log' >"$state/coop/p1/save/game.bin"
  printf 'x' >"$state/coop/p1/user/cache/fontconfig/abc-x86_64.cache-12"
  ln -s abc-x86_64.cache-12 "$state/coop/p1/user/cache/fontconfig/abc-x86_64.cache-10"
  ln -s abc-x86_64.cache-12 "$state/coop/p2/user/cache/fontconfig/abc-x86_64.cache-10"
  gotg saves push env-wwhd-2p
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"cross a symlink"* ]]
  [ "$(remote_generation env-wwhd-2p)" = 1 ]
  curl -gfsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/saves/env-wwhd-2p" -o "$TEST_TMP/b.tar.zst"
  tar --zstd -tf "$TEST_TMP/b.tar.zst" >"$TEST_TMP/b.list"
  grep -q 'coop/p1/save/game.bin' "$TEST_TMP/b.list"
  ! grep -q 'cache' "$TEST_TMP/b.list"
}

@test "the same links with no exclude still refuse the push" {
  fake_env env-wwhd-2p '["coop/**"]' '["coop/*/user/states/**"]'
  local state
  state="$(state_of env-wwhd-2p)"
  mkdir -p "$state/coop/p1/save" "$state/coop/p1/user/cache/fontconfig"
  printf 'quest log' >"$state/coop/p1/save/game.bin"
  ln -s abc-x86_64.cache-12 "$state/coop/p1/user/cache/fontconfig/abc-x86_64.cache-10"
  gotg saves push env-wwhd-2p
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"coop/p1/user/cache/fontconfig/abc-x86_64.cache-10 -> abc-x86_64.cache-12"* ]]
}

@test "a set holding only settings is not pushed, and says so" {
  fake_env_full "$LARP" '["larp/data/*/saves/**"]' '["larp/data/settings.ini"]'
  local state
  state="$(state_of "$LARP")"
  mkdir -p "$state/larp/data"
  printf 'x' >"$state/larp/data/settings.ini"

  gotg saves push "$LARP"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"only settings here, not one save"* ]]
  [[ "$stderr" == *"larp/data/*/saves/**"* ]]
  [ "$(remote_generation "$LARP")" = 0 ]

  gotg saves status "$LARP"
  [[ "$output" == *"not one of them a save"* ]]
  gotg saves check "$LARP" --json
  [ "$(jq -r '.here.saves' <<<"$output")" = false ]

  mkdir -p "$state/larp/data/7952987A/saves/v3"
  printf 'save' >"$state/larp/data/7952987A/saves/v3/0"
  gotg saves push "$LARP"
  [ "$status" -eq 0 ]
  [ "$(remote_generation "$LARP")" = 1 ]
  # The settings ride along with the save.
  find "$SAVES_DATA_DIR" -path "*/$LARP/*" -type f -print0 |
    xargs -0 -n1 tar --zstd -tf 2>/dev/null | grep -x 'larp/data/settings.ini' >/dev/null
}

@test "a variant with savesOf pushes the owner's set, with only itself built" {
  fake_env_full "$VODKA" '["larp/data/*/saves/**"]' '["larp/data/settings.ini"]' "$LARP"
  local larp
  larp="$(state_of "$LARP")"
  mkdir -p "$larp/larp/data/7952987A/saves/v3"
  printf 'save' >"$larp/larp/data/7952987A/saves/v3/0"

  gotg saves push "$VODKA"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"$VODKA plays the saves of $LARP"* ]]
  [ "$(remote_generation "$LARP")" = 1 ]
  [ "$(remote_generation "$VODKA")" = 0 ]

  # --all names the set once, however many environments play it.
  fake_env_full "$LARP" '["larp/data/*/saves/**"]' '["larp/data/settings.ini"]'
  gotg saves status --all
  [ "$status" -eq 0 ]
  [ "$(grep -c "^$LARP\$" <<<"$output")" = 1 ]
  [[ "$output" != *"$VODKA"$'\n'* ]]
}

@test "the watcher for a savesOf variant pushes the owner's set" {
  fake_env_full "$VODKA" '["larp/data/*/saves/**"]' '[]' "$LARP"
  local larp
  larp="$(state_of "$LARP")"
  mkdir -p "$larp/larp/data/7952987A/saves"
  printf 'save' >"$larp/larp/data/7952987A/saves/0"
  sleep 0.01 &
  local gone=$!
  wait "$gone"
  run --separate-stderr timeout 30 "$GOTG_BIN" saves watch "$VODKA" --follow "$gone"
  [ "$status" -eq 0 ]
  [ "$(remote_generation "$LARP")" = 1 ]
}

@test "status, push and pull take a variant, as check does" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  fake_env_full env-n64 '["saves/**"]'
  fake_env_full "$LARP" '["saves/**"]'
  mkdir -p "$(state_of "$LARP")/saves"
  printf 'save' >"$(state_of "$LARP")/saves/zelda.ram"

  gotg saves status usa.zelda larp
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"runs in $LARP"* ]]
  [[ "$output" == *"1 file(s)"* ]]

  gotg saves push usa.zelda larp
  [ "$status" -eq 0 ]
  [ "$(remote_generation "$LARP")" = 1 ]
  [ "$(remote_generation env-n64)" = 0 ]

  gotg saves pull usa.zelda larp
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"$LARP"* ]]
}

@test "a word past <id> [variant] is refused, not taken as the variant" {
  add_game n64 usa.zelda.z64 "rom" "Zelda"
  fake_env_full env-n64 '["saves/**"]'
  fake_env_full "$LARP" '["saves/**"]'
  mkdir -p "$(state_of env-n64)/saves"
  printf 'save' >"$(state_of env-n64)/saves/zelda.ram"

  local verb
  for verb in status push pull sync check list; do
    gotg saves "$verb" usa.zelda larp vodka
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"unexpected argument: vodka"* ]]
  done
  [ "$(remote_generation env-n64)" = 0 ]
  [ "$(remote_generation "$LARP")" = 0 ]
}

@test "a variant after an environment name is refused, not ignored" {
  fake_env_full env-n64 '["saves/**"]'
  mkdir -p "$(state_of env-n64)/saves"
  printf 'save' >"$(state_of env-n64)/saves/zelda.ram"

  local verb
  for verb in status push pull; do
    gotg saves "$verb" env-n64 vodka
    [ "$status" -ne 0 ]
    [[ "$stderr" == *"env-n64 already names an environment"* ]]
  done
  gotg saves status --all vodka
  [ "$status" -ne 0 ]
  [ "$(remote_generation env-n64)" = 0 ]

  # The environment name alone still works, as it did.
  gotg saves push env-n64
  [ "$status" -eq 0 ]
  [ "$(remote_generation env-n64)" = 1 ]
}

# The desktop on 2026-12-15: vodka generation 22 held 20 files, none under
# saves/. After a real copy of the saves (no link), generation 23 held 15 there.
@test "20 files with none under saves/ are not a generation; 15 saves make one" {
  fake_env_full "$VODKA" '["vodka-data/*/saves/**"]' '["vodka-data/settings.ini", "vodka-data/bindings.ini"]'
  local data i
  data="$(state_of "$VODKA")/vodka-data"
  mkdir -p "$data/7952987A/crashes" "$data/temp"
  printf 'x' >"$data/settings.ini"
  printf 'x' >"$data/bindings.ini"
  for i in $(seq 1 12); do printf 'c' >"$data/7952987A/crashes/$i.log"; done
  for i in $(seq 1 6); do printf 't' >"$data/temp/$i"; done
  [ "$(find "$data" -type f | wc -l)" = 20 ]

  gotg saves push "$VODKA"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"only settings here, not one save"* ]]
  [ "$(remote_generation "$VODKA")" = 0 ]

  mkdir -p "$data/7952987A/saves"
  for i in $(seq 1 15); do printf 's' >"$data/7952987A/saves/$i"; done
  gotg saves push "$VODKA"
  [ "$status" -eq 0 ]
  [ "$(remote_generation "$VODKA")" = 1 ]
  local members
  members="$(find "$SAVES_DATA_DIR" -path "*/$VODKA/*" -type f -print0 |
    xargs -0 -n1 tar --zstd -tf 2>/dev/null | grep -v '/$')"
  [ "$(grep -c '^vodka-data/7952987A/saves/' <<<"$members")" = 15 ]
  # Crash logs and temp/ are not part of the set.
  [ "$(grep -c '^vodka-data/' <<<"$members")" = 17 ]
}
