#!/usr/bin/env bats
# What is out of date here: gotg, the picker, and the games -- answered from
# a cache for the picker, worked out by `gotg update --check`, and done by
# `gotg update self` and `gotg update <platform>/<id>`. See
# src/client/lib/updates.sh and library-play.sh.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR"
  : >"$GOTG_ENV_DIR/n64.nix"
  mkdir -p "$TEST_TMP/data"
  echo '{}' >"$TEST_TMP/data/overrides.json"
  export GOTG_DATA="$TEST_TMP/data"
  add_game n64 "usa.zelda.z64" "rom" "Zelda"
  gotg refresh
  export GOTG_LIBRARY="$TEST_TMP/library"
  mkdir -p "$GOTG_LIBRARY"
  : >"$GOTG_LIBRARY/flake.nix"
  lock_gotg_at "aaaaaaaa"
  # What the shim answers; a test exports its own before asking.
  export LIBRARY_LATEST="aaaaaaaa" EVAL_GAMES_JSON='{}'
  # The deletion after update self runs detached; here, in line, unless a test asks.
  export GOTG_CLEAN_DETACH=0
  updates_nix
}

teardown() {
  stop_saves_service
}

GAMES() { printf '%s/games' "$GOTG_STATE_DIR"; }
APP_ROOT() { printf '%s/app' "$GOTG_STATE_DIR"; }
UI_ROOT() { printf '%s/picker' "$GOTG_STATE_DIR"; }
cache_file() { printf '%s/updates.json' "$GOTG_STATE_DIR"; }
sha() { printf "$1%.0s" {1..64}; }

# A library lock whose gotg input is GitHub's, locked at one revision.
lock_gotg_at() {
  jq -n --arg rev "$1" '{nodes: {gotg: {original: {type: "github", owner: "dscrawford", repo: "GamesOnTheGo"},
                                       locked: {type: "github", rev: $rev}}}}' >"$GOTG_LIBRARY/flake.lock"
}

# A nix that answers every question the client asks, and records each call:
# `flake metadata` with LIBRARY_LATEST as the head; `eval` of the games with
# EVAL_GAMES_JSON and of the apps with EVAL_APPS_JSON; `flake update`, which
# moves the lock's gotg to ffffffff so a restore is observable; `build
# --no-link --print-out-paths`, a store path per installable; `build <store
# path> -o <root>`, a root that is that path; and `build <installable> -o
# <root>`, a game root that says which game it is, as library.bats' does.
# NIX_OFFLINE refuses everything; FAIL_MATCH is a regex over the argv that
# refuses one call.
updates_nix() {
  export NIX_LOG="$TEST_TMP/nix.log" GOTG_NIX="$TEST_TMP/bin/nix" SHIM_BASH
  SHIM_BASH="$(command -v bash)"
  mkdir -p "$TEST_TMP/bin"
  cat >"$GOTG_NIX" <<'SHIM'
#!/usr/bin/env bash
# One line a call: the evaluation's expression spans many.
all="$*"
printf '%s\n' "${all//$'\n'/ }" >>"$NIX_LOG"
[[ -z "${NIX_OFFLINE:-}" ]] || exit 1
if [[ "$1" == run ]]; then echo "ran: $*"; exit 0; fi
if [[ -n "${FAIL_MATCH:-}" && "$*" =~ $FAIL_MATCH ]]; then echo "error: refused by the test" >&2; exit 1; fi
case "$1 $2" in
  "flake metadata") printf '{"locked":{"rev":"%s"}}\n' "$LIBRARY_LATEST"; exit 0 ;;
  "flake update")
    lib="${*: -1}"
    if [[ " $* " == *" gotg "* ]]; then
      jq '.nodes.gotg.locked.rev = "ffffffff"' "$lib/flake.lock" >"$lib/flake.lock.new" && mv "$lib/flake.lock.new" "$lib/flake.lock"
    fi
    exit 0 ;;
  "eval --json")
    printf '%s\n' "$GOTG_EVAL_ROOTS" >>"$NIX_LOG.args"
    games="${EVAL_ROOTS_JSON:-}"
    if [[ -z "$games" ]]; then
      jq -e . >/dev/null 2>&1 <<<"$EVAL_GAMES_JSON" || { printf '%s\n' "$EVAL_GAMES_JSON"; exit 0; }
      games="$(jq -c 'map_values(if . == null then {gone: true} else {out: ., drv: (. + ".drv")} end)' <<<"$EVAL_GAMES_JSON")"
    fi
    jq -nc --argjson args "$GOTG_EVAL_ROOTS" --argjson games "$games" --arg store "$TEST_TMP/store" \
      --argjson apps "${EVAL_APPS_JSON:-null}" --arg catalog "${LIBRARY_CATALOG:-}" '
      def pkg: if . == "catalog" then (if $catalog == "" then {error: true} else {out: $catalog, drv: ($catalog + ".drv")} end)
               elif . == "gotg" and $apps.gotg then {out: $apps.gotg, drv: ($apps.gotg + ".drv")}
               elif . == "gotg-ui" and $apps.ui then {out: $apps.ui, drv: ($apps.ui + ".drv")}
               else {out: ($store + "/" + . + "-out"), drv: ($store + "/" + . + "-out.drv")} end;
      {packages: ($args.packages | map({key: ., value: pkg}) | from_entries), games: $games}'
    exit 0 ;;
esac
if [[ "$1 $2" == "path-info --json" ]]; then shift 2; jq -nc '$ARGS.positional | map({path: ., narSize: 1048576})' --args "$@"; exit 0; fi
if [[ "$1 $2" == "store delete" ]]; then
  shift 2; for p in "$@"; do rm -rf "$p"; printf '%s\n' "$p" >>"$NIX_LOG.deleted"; done; exit 0
fi
if [[ "$1" == build && "$*" == *"#catalog"* ]]; then
  [[ -n "${LIBRARY_CATALOG:-}" ]] || exit 1
  prev=""; for arg in "$@"; do [[ "$prev" == "-o" ]] && { rm -f "$arg"; ln -sfn "$LIBRARY_CATALOG" "$arg"; exit 0; }; prev="$arg"; done
  exit 1
fi
if [[ "$1" == build && "$*" == *"^out"* ]]; then
  for arg in "$@"; do
    [[ "$arg" == *"^out" ]] || continue
    name="${arg%.drv^out}"
    [[ -n "${BUILD_FAIL:-}" && "$name" =~ $BUILD_FAIL ]] && { echo "error: build of $arg failed" >&2; continue; }
    [[ -e "$name" ]] || mkdir -p "$name/bin"
    [[ "$*" != *--print-out-paths* ]] || printf '%s\n' "$name"
    link=""; prev=""; for a in "$@"; do [[ "$prev" == "-o" ]] && link="$a"; prev="$a"; done
    [[ -z "$link" ]] || { rm -rf "$link"; ln -sfn "$name" "$link"; }
  done
  exit 0
fi
if [[ "$1" == build && "$*" == *"--print-out-paths"* ]]; then
  for arg in "$@"; do case "$arg" in *"#"*) echo "$TEST_TMP/store/${arg#*#}-out" ;; esac; done
  exit 0
fi
if [[ "$1" == build && "$*" == *"--no-link"* ]]; then exit 0; fi
out="" prev="" installable=""
for arg in "$@"; do
  [[ "$prev" == "-o" ]] && out="$arg"
  [[ "$arg" == *"#"* ]] && installable="$arg"
  prev="$arg"
done
[[ -n "$out" ]] || exit 1
if [[ "$2" == "$TEST_TMP/store/"* ]]; then
  # Several paths are out, out-1, ... as nix makes them.
  i=0; shift
  for p in "$@"; do
    [[ "$p" == "$TEST_TMP/store/"* ]] || continue
    link="$out"; ((i == 0)) || link="$out-$i"
    mkdir -p "$p/bin"; rm -rf "$link"; ln -sfn "$p" "$link"; i=$((i + 1))
  done
  exit 0
fi
rm -rf "$out"; mkdir -p "$out/bin"
printf '#!%s\necho "%s ran with: $*"\n' "$SHIM_BASH" "${installable#*#}" >"$out/bin/gotg-game"
chmod +x "$out/bin/gotg-game"
SHIM
  sed -i "1s|.*|#!$SHIM_BASH|" "$GOTG_NIX"
  chmod +x "$GOTG_NIX"
  # nix-store: a path's references are its <path>.refs file; dead is every
  # path under store/ no link in the state directory reaches.
  export GOTG_NIX_STORE="$TEST_TMP/bin/nix-store"
  cat >"$GOTG_NIX_STORE" <<'SHIM'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$NIX_LOG.store"
closure() { local p; for p in "$@"; do printf '%s\n' "$p"; [[ ! -f "$p.refs" ]] || cat "$p.refs"; done; }
case "$1 $2" in
  "--query --requisites") shift 2; closure "$@" | sort -u ;;
  "--gc --print-dead")
    comm -23 <(find "$TEST_TMP/store" -mindepth 1 -maxdepth 1 ! -name '*.drv' ! -name '*.refs' | sort -u) \
      <(closure $(find "$GOTG_STATE_DIR" -type l -exec readlink {} \;) | sort -u) ;;
  *) exit 1 ;;
esac
SHIM
  sed -i "1s|.*|#!$SHIM_BASH|" "$GOTG_NIX_STORE"
  chmod +x "$GOTG_NIX_STORE"
}

# A game's root as `gotg update` would leave it: a link under games/ to a
# store path, made by hand so a test can say what it points at.
root_for() {
  local attr="$1" path="$2"
  mkdir -p "$(GAMES)" "$TEST_TMP/store/$path/bin"
  ln -sfn "$TEST_TMP/store/$path" "$(GAMES)/$attr"
}
real_root() { printf '%s/store/%s' "$TEST_TMP" "$1"; }

wants() { export EVAL_GAMES_JSON="$1"; }

# --- the quick question ----------------------------------------------------------

@test "with nothing checked yet, complete updates says pending and nothing else, and asks nix nothing" {
  gotg complete updates
  [ "$status" -eq 0 ]
  [ "$(jq -r .version <<<"$output")" = 1 ]
  [ "$(jq -r .pending <<<"$output")" = true ]
  [ "$(jq -r '.games | length' <<<"$output")" = 0 ]
  [ "$(jq -r .gotg.available <<<"$output")" = false ]
  [ ! -e "$NIX_LOG" ]
}

@test "a corrupt or wrongly typed cache still answers, as pending, and does not kill the client" {
  local body
  for body in 'garbage' '{"stamp": 5, "stale": "yes", "checked_at": "x"}' '[]'; do
    printf '%s' "$body" >"$(cache_file)"
    gotg complete updates
    [ "$status" -eq 0 ] || { echo "cache: $body" >&2; return 1; }
    [ "$(jq -r .version <<<"$output")" = 1 ]
    [ "$(jq -r .pending <<<"$output")" = true ]
  done
}

@test "a library in the store cannot be updated, and says so" {
  export GOTG_LIBRARY="/nix/store/zzzz-library"
  gotg complete updates
  [ "$(jq -r .writable <<<"$output")" = false ]
  export GOTG_LIBRARY="$TEST_TMP/library"
  gotg complete updates
  [ "$(jq -r .writable <<<"$output")" = true ]
}

# --- the check -------------------------------------------------------------------

@test "a check asks where gotg came from for its head, and a lock behind it is behind" {
  export LIBRARY_LATEST="bbbbbbbb"
  gotg update --check
  [ "$status" -eq 0 ]
  grep -q "^flake metadata --refresh --json github:dscrawford/GamesOnTheGo" "$NIX_LOG"
  [ "$(jq -r .gotg.locked <<<"$output")" = aaaaaaaa ]
  [ "$(jq -r .gotg.latest <<<"$output")" = bbbbbbbb ]
  [ "$(jq -r .gotg.behind <<<"$output")" = true ]
  [ "$(jq -r .gotg.available <<<"$output")" = true ]
  [ "$(jq -r .pending <<<"$output")" = false ]
  # And the answer is now the cache's, for the quick question.
  gotg complete updates
  [ "$(jq -r .gotg.behind <<<"$output")" = true ]
}

@test "a lock at the head is not behind, and roots never made are not unbuilt" {
  gotg update --check
  [ "$(jq -r .gotg.behind <<<"$output")" = false ]
  [ "$(jq -r .gotg.unbuilt <<<"$output")" = false ]
  [ "$(jq -r .gotg.available <<<"$output")" = false ]
}

@test "offline, the last head is kept and the answer says it is stale" {
  export LIBRARY_LATEST="bbbbbbbb"
  gotg update --check
  export NIX_OFFLINE=1
  gotg update --check --force
  [ "$status" -eq 0 ]
  [ "$(jq -r .gotg.latest <<<"$output")" = bbbbbbbb ]
  [ "$(jq -r .stale <<<"$output")" = true ]
}

@test "a check within its interval asks nix nothing; --force asks again" {
  gotg update --check
  rm -f "$NIX_LOG"
  gotg update --check
  [ ! -e "$NIX_LOG" ]
  gotg update --check --force
  grep -q "flake metadata" "$NIX_LOG"
}

@test "inside the evaluation's interval, a head older than its own is asked again, alone" {
  gotg update --check
  rm -f "$NIX_LOG"
  export LIBRARY_LATEST="bbbbbbbb"
  # A push since: the head is the one thing that moved, and it is cheap to ask.
  jq '.rev_at -= 601' "$(cache_file)" >"$(cache_file).new" && mv "$(cache_file).new" "$(cache_file)"
  gotg update --check
  [ "$status" -eq 0 ]
  grep -q "^flake metadata --refresh --json" "$NIX_LOG"
  ! grep -q "^eval" "$NIX_LOG"
  gotg complete updates
  [ "$(jq -r .gotg.latest <<<"$output")" = bbbbbbbb ]
  [ "$(jq -r .gotg.available <<<"$output")" = true ]
}

@test "a launch from a terminal says when the library is behind" {
  export LIBRARY_LATEST="bbbbbbbb"
  gotg update --check
  load_client_libs
  run launch_update_notice
  [[ "$output" == *"GOTG has an update"* ]]
}

@test "a library whose gotg is not GitHub's has no head to be behind" {
  jq -n '{nodes: {gotg: {original: {type: "path", path: "/home/me/GOTG"}, locked: {type: "path", rev: "cccccccc"}}}}' \
    >"$GOTG_LIBRARY/flake.lock"
  gotg update --check
  [ "$status" -eq 0 ]
  ! grep -q "flake metadata" "$NIX_LOG"
  [ "$(jq -r .gotg.behind <<<"$output")" = false ]
}

@test "a lock with no gotg node, or one that is not JSON, is checked and is not behind" {
  local lock
  for lock in '{"nodes":{"root":{"inputs":{}}},"version":7}' 'not json'; do
    rm -f "$NIX_LOG" "$(cache_file)"
    printf '%s' "$lock" >"$GOTG_LIBRARY/flake.lock"
    gotg update --check
    [ "$status" -eq 0 ] || { echo "lock: $lock" >&2; return 1; }
    ! grep -q "flake metadata" "$NIX_LOG"
    [ "$(jq -r .gotg.behind <<<"$output")" = false ]
  done
}

@test "an evaluation that answers garbage keeps the last answer, says stale, and leaves no half-written cache" {
  root_for n64.usa.zelda zelda
  wants "$(jq -nc --arg z "$(real_root new-zelda)" '{"n64.usa.zelda": $z}')"
  gotg update --check
  wants 'not json'
  gotg update --check --force
  [ "$status" -eq 0 ]
  [ "$(jq -r .stale <<<"$output")" = true ]
  [ "$(jq -r '.want["n64.usa.zelda"]' "$(cache_file)")" = "$(real_root new-zelda)" ]
  [ ! -e "$(cache_file).tmp" ]
}

# --- games -----------------------------------------------------------------------

@test "a game whose root is not what the library would build has an update; one that is does not" {
  root_for n64.usa.zelda old-zelda
  root_for n64.usa.mario mario
  wants "$(jq -nc --arg z "$(real_root new-zelda)" --arg m "$(real_root mario)" '{"n64.usa.zelda": $z, "n64.usa.mario": $m}')"
  gotg update --check
  [ "$status" -eq 0 ]
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["n64/usa.zelda"]' ]
  [ "$(jq -c '.games[0].attrs' <<<"$output")" = '["n64.usa.zelda"]' ]
  [ "$(jq -c '.games[0].reasons' <<<"$output")" = '["build"]' ]
}

@test "variants of one game are gathered under it, and only the stale ones are named" {
  root_for n64.usa.zelda zelda
  root_for n64.usa.zelda.rando old-rando
  root_for n64.usa.zelda.rando-hd old-hd
  wants "$(jq -nc --arg z "$(real_root zelda)" --arg r "$(real_root new-rando)" --arg h "$(real_root new-hd)" \
    '{"n64.usa.zelda": $z, "n64.usa.zelda.rando": $r, "n64.usa.zelda.rando-hd": $h}')"
  gotg update --check
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["n64/usa.zelda"]' ]
  [ "$(jq -c '.games[0].attrs | sort' <<<"$output")" = '["n64.usa.zelda.rando","n64.usa.zelda.rando-hd"]' ]
  [ "$(jq -c '.games[0].reasons' <<<"$output")" = '["build"]' ]
  # The current plain root was stamped current; the stale variants were not.
  [ -e "$(GAMES)/n64.usa.zelda.by" ]
  [ ! -e "$(GAMES)/n64.usa.zelda.rando.by" ]
}

@test "a root the library no longer has (want null) is not an update" {
  root_for n64.usa.zelda.rando old
  wants '{"n64.usa.zelda.rando": null}'
  gotg update --check
  [ "$(jq -r '.games | length' <<<"$output")" = 0 ]
}

@test "a root that is current is stamped current, and the stamp says nothing once the lock moves" {
  root_for n64.usa.zelda zelda
  wants "$(jq -nc --arg z "$(real_root zelda)" '{"n64.usa.zelda": $z}')"
  gotg update --check
  [ "$(cat "$(GAMES)/n64.usa.zelda.by")" = "$GOTG_LIBRARY $(sha256sum "$GOTG_LIBRARY/flake.lock" | cut -d' ' -f1)" ]
  # The lock moves: the evaluation was for the old one, so nothing is said.
  lock_gotg_at "dddddddd"
  gotg complete updates
  [ "$(jq -r .pending <<<"$output")" = true ]
  [ "$(jq -r '.games | length' <<<"$output")" = 0 ]
  # A new check says what the new lock wants.
  wants "$(jq -nc --arg z "$(real_root newer-zelda)" '{"n64.usa.zelda": $z}')"
  gotg update --check
  [ "$(jq -r .pending <<<"$output")" = false ]
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["n64/usa.zelda"]' ]
}

@test "the picker's and the client's roots are unbuilt when they are not what the lock would build" {
  mkdir -p "$TEST_TMP/store/app-gotg" "$TEST_TMP/store/old-ui" "$TEST_TMP/store/new-ui" "$GOTG_STATE_DIR"
  ln -sfn "$TEST_TMP/store/app-gotg" "$(APP_ROOT)"
  ln -sfn "$TEST_TMP/store/old-ui" "$(UI_ROOT)"
  export EVAL_APPS_JSON="$(jq -nc --arg a "$TEST_TMP/store/app-gotg" --arg u "$TEST_TMP/store/new-ui" '{gotg: $a, ui: $u}')"
  gotg update --check
  [ "$(jq -r .gotg.unbuilt <<<"$output")" = true ]
  [ "$(jq -r .gotg.available <<<"$output")" = true ]
  [ "$(jq -r .gotg.picker <<<"$output")" = "$TEST_TMP/store/old-ui" ]
  [ "$(jq -r .gotg.picker_current <<<"$output")" = false ]
  ln -sfn "$TEST_TMP/store/new-ui" "$(UI_ROOT)"
  gotg complete updates
  [ "$(jq -r .gotg.unbuilt <<<"$output")" = false ]
  [ "$(jq -r .gotg.picker_current <<<"$output")" = true ]
}

@test "an installed bundle missing a release the catalog attached has an update" {
  local dir="$SERVICE_LIBRARY_DIR/switch"
  mkdir -p "$dir/upd"
  printf 'base' >"$dir/world.link.nsp"
  printf 'update' >"$dir/upd/u.rar"
  add_member_game switch world.link "Link" single_file "$(jq -n --arg d "$dir" --arg a "$(sha a)" --arg b "$(sha b)" \
    '[{name: "world.link.nsp", path: ($d + "/world.link.nsp"), size_bytes: 4, mtime: 1, sha256: $a},
      {name: "extras/update_1.1.0/u.rar", path: ($d + "/upd/u.rar"), size_bytes: 6, mtime: 1, sha256: $b}]')"
  # The service's catalog, not the library's pinned copy: with a library set,
  # refresh builds the pin through the nix shim, which knows no catalog.
  GOTG_LIBRARY= gotg refresh
  mkdir -p "$GOTG_GAMES_DIR/switch/world.link/extras"
  printf 'base' >"$GOTG_GAMES_DIR/switch/world.link/world.link.nsp"
  gotg complete updates
  [ "$status" -eq 0 ]
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["switch/world.link"]' ]
  [ "$(jq -c '.games[0].reasons' <<<"$output")" = '["extras"]' ]
  # The release arrives beside it: nothing to say.
  touch "$GOTG_GAMES_DIR/switch/world.link/extras/update_1.1.0-u.rar"
  gotg complete updates
  [ "$(jq -r '.games | length' <<<"$output")" = 0 ]
}

@test "an n64 game lacking its mod release has an extras update" {
  local dir="$SERVICE_LIBRARY_DIR/n64"
  mkdir -p "$dir/mods"
  printf 'rom' >"$dir/usa.paper_mario.z64"
  printf 'pack' >"$dir/mods/paperboat-hd.o2r"
  add_member_game n64 usa.paper_mario "Paper Mario" single_file "$(jq -n --arg d "$dir" --arg a "$(sha a)" --arg b "$(sha b)" \
    '[{name: "usa.paper_mario.z64", path: ($d + "/usa.paper_mario.z64"), size_bytes: 3, mtime: 1, sha256: $a},
      {name: "extras/mod_refolded/paperboat-hd.o2r", path: ($d + "/mods/paperboat-hd.o2r"), size_bytes: 4, mtime: 1, sha256: $b}]')"
  GOTG_LIBRARY= gotg refresh
  mkdir -p "$GOTG_GAMES_DIR/n64/usa.paper_mario/extras"
  printf 'rom' >"$GOTG_GAMES_DIR/n64/usa.paper_mario/usa.paper_mario.z64"
  gotg complete updates
  [ "$status" -eq 0 ]
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["n64/usa.paper_mario"]' ]
  [ "$(jq -c '.games[0].reasons' <<<"$output")" = '["extras"]' ]
}

@test "a game still installed as a plain file is behind the mod its row carries" {
  local dir="$SERVICE_LIBRARY_DIR/n64"
  mkdir -p "$dir/mods"
  printf 'rom' >"$dir/usa.paper_mario.z64"
  printf 'pack' >"$dir/mods/paperboat-hd.o2r"
  add_member_game n64 usa.paper_mario "Paper Mario" single_file "$(jq -n --arg d "$dir" --arg a "$(sha a)" --arg b "$(sha b)" \
    '[{name: "usa.paper_mario.z64", path: ($d + "/usa.paper_mario.z64"), size_bytes: 3, mtime: 1, sha256: $a},
      {name: "extras/mod_refolded/paperboat-hd.o2r", path: ($d + "/mods/paperboat-hd.o2r"), size_bytes: 4, mtime: 1, sha256: $b}]')"
  GOTG_LIBRARY= gotg refresh
  mkdir -p "$GOTG_GAMES_DIR/n64"
  printf 'rom' >"$GOTG_GAMES_DIR/n64/usa.paper_mario.z64"
  gotg complete updates
  [ "$status" -eq 0 ]
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["n64/usa.paper_mario"]' ]
  [ "$(jq -c '.games[0].reasons' <<<"$output")" = '["extras"]' ]
}

@test "a check refreshes the library's catalog first, so a mod attached since shows" {
  local dir="$SERVICE_LIBRARY_DIR/n64"
  mkdir -p "$dir/mods" "$GOTG_GAMES_DIR/n64"
  printf 'rom' >"$dir/usa.paper_mario.z64"
  printf 'rom' >"$GOTG_GAMES_DIR/n64/usa.paper_mario.z64"
  printf 'pack' >"$dir/mods/paperboat-hd.o2r"
  add_member_game n64 usa.paper_mario "Paper Mario" single_file "$(jq -n --arg d "$dir" --arg a "$(sha a)" --arg b "$(sha b)" \
    '[{name: "usa.paper_mario.z64", path: ($d + "/usa.paper_mario.z64"), size_bytes: 3, mtime: 1, sha256: $a},
      {name: "extras/mod_refolded/paperboat-hd.o2r", path: ($d + "/mods/paperboat-hd.o2r"), size_bytes: 4, mtime: 1, sha256: $b}]')"
  curl -sf -H "Authorization: Bearer $(jq -r .token "$GOTG_CONFIG_DIR/api.json")" "$GOTG_SERVICE_URL/catalog" >"$TEST_TMP/catalog.json"
  export LIBRARY_CATALOG="$TEST_TMP/catalog.json"
  gotg update --check --force
  [ "$status" -eq 0 ]
  grep -qx "flake update catalog --flake $GOTG_LIBRARY" "$NIX_LOG"
  gotg complete updates
  [ "$(jq -c '.games | map(.key)' <<<"$output")" = '["n64/usa.paper_mario"]' ]
  [ "$(jq -c '.games[0].reasons' <<<"$output")" = '["extras"]' ]
}

@test "a check whose catalog cannot be read keeps the one it has" {
  export FAIL_MATCH='#catalog'
  gotg update --check --force
  [ "$status" -eq 0 ]
  jq -e '.games | length > 0' "$GOTG_CACHE_FILE" >/dev/null
  gotg complete updates
  [ "$status" -eq 0 ]
  [ "$(jq -r '.games | length' <<<"$output")" = 0 ]
}

# --- every game, from one evaluation ---------------------------------------------

# What the one evaluation answers for each root: an attribute and the store
# name it builds to, as {out, drv}, or `gone`.
roots_want() {
  local json='{}' attr name
  while (($# > 0)); do
    attr="$1" name="$2"
    shift 2
    if [[ "$name" == gone ]]; then
      json="$(jq -c --arg a "$attr" '.[$a] = {gone: true}' <<<"$json")"
    else
      json="$(jq -c --arg a "$attr" --arg o "$TEST_TMP/store/$name" '.[$a] = {out: $o, drv: ($o + ".drv")}' <<<"$json")"
    fi
  done
  export EVAL_ROOTS_JSON="$json"
}
# Builds that asked for a game: the client's and the picker's ride in the same one.
game_builds() { grep -- '\^out' "$NIX_LOG" | sed -E 's#[^ ]*-out\.drv\^out##g' | grep -c '\^out' || true; }
evals() { grep -c '^eval ' "$NIX_LOG" || true; }

# The client, the picker and the catalog already what the library builds.
tools_current() {
  mkdir -p "$TEST_TMP/store/gotg-out/bin" "$TEST_TMP/store/gotg-ui-out/bin"
  ln -sfn "$TEST_TMP/store/gotg-out" "$(APP_ROOT)"
  ln -sfn "$TEST_TMP/store/gotg-ui-out" "$(UI_ROOT)"
  cp "$GOTG_CACHE_FILE" "$TEST_TMP/catalog.json"
  # As mkLibrary's catalog package is: a link to the pinned file.
  ln -sfn "$TEST_TMP/catalog.json" "$TEST_TMP/store/gotg-catalog"
  export LIBRARY_CATALOG="$TEST_TMP/store/gotg-catalog"
  ln -sfn "$LIBRARY_CATALOG" "$GOTG_CACHE_FILE"
}

@test "an update where nothing moved builds no game, and says how many were already current" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.mario mario
  roots_want n64.usa.zelda zelda n64.usa.mario mario
  gotg update
  [ "$status" -eq 0 ]
  [ "$(game_builds)" = 0 ]
  ! grep -q '#n64\.' "$NIX_LOG"
  [ "$(evals)" = 1 ]
  [[ "$stderr" == *"2 game(s) already up to date"* ]]
  # Stamped current, so a launch does not rebuild them either.
  [ "$(cat "$(GAMES)/n64.usa.zelda.by")" = "$(cat "$(GAMES)/n64.usa.mario.by")" ]
  [[ "$(cat "$(GAMES)/n64.usa.zelda.by")" == "$GOTG_LIBRARY "* ]]
}

@test "the games that moved are built together, in one nix build, from one evaluation" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.mario mario
  root_for n64.usa.kirby kirby
  roots_want n64.usa.zelda zelda-2 n64.usa.mario mario n64.usa.kirby kirby-2
  gotg update
  [ "$status" -eq 0 ]
  [ "$(evals)" = 1 ]
  [ "$(grep -c -- '\^out' "$NIX_LOG")" = 1 ]
  local line
  line="$(grep -- '\^out' "$NIX_LOG")"
  [[ "$line" == *"--keep-going"* && "$line" == *"--print-out-paths"* ]]
  # The client and the picker in the same build as the games.
  [[ "$line" == *"/gotg-out.drv^out"* && "$line" == *"/gotg-ui-out.drv^out"* ]]
  [[ "$line" == *"zelda-2.drv^out"* && "$line" == *"kirby-2.drv^out"* && "$line" != *"/mario.drv"* ]]
  [ "$(readlink -f "$(GAMES)/n64.usa.zelda")" = "$TEST_TMP/store/zelda-2" ]
  [ "$(readlink -f "$(GAMES)/n64.usa.kirby")" = "$TEST_TMP/store/kirby-2" ]
  [ "$(readlink -f "$(GAMES)/n64.usa.mario")" = "$TEST_TMP/store/mario" ]
  [[ "$stderr" == *"n64.usa.zelda: up to date"* && "$stderr" == *"1 game(s) already up to date"* ]]
}

@test "a game that does not build fails alone: the others are still placed, and its root is kept" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.kirby kirby
  roots_want n64.usa.zelda zelda-2 n64.usa.kirby kirby-2
  export BUILD_FAIL='kirby-2$'
  gotg update
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"n64.usa.kirby: could not rebuild"* ]]
  [[ "$stderr" == *"1 game(s) did not rebuild"* ]]
  [ "$(readlink -f "$(GAMES)/n64.usa.zelda")" = "$TEST_TMP/store/zelda-2" ]
  [ "$(readlink -f "$(GAMES)/n64.usa.kirby")" = "$TEST_TMP/store/kirby" ]
}

@test "GOTG_UPDATE_JOBS caps how many games build at once" {
  prep_self_update
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  export GOTG_UPDATE_JOBS=3
  gotg update
  [ "$status" -eq 0 ]
  grep -- '\^out' "$NIX_LOG" | grep -- '--max-jobs 3' >/dev/null
}

# The owner's desktop: 15 nix calls and 35 s for an update that changed
# nothing. Now one move of the pin and one evaluation; a build only for what moved.
@test "an update where nothing moved is one flake update and one evaluation, and nothing else" {
  prep_self_update
  tools_current
  root_for n64.usa.zelda zelda
  root_for n64.usa.mario mario
  roots_want n64.usa.zelda zelda n64.usa.mario mario
  : >"$NIX_LOG"
  gotg update
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$NIX_LOG")" = 2 ]
  grep -q "^flake update gotg catalog --flake $GOTG_LIBRARY\$" "$NIX_LOG"
  grep -q '^eval --json --impure --expr' "$NIX_LOG"
}

@test "update self where nothing moved is the same two calls" {
  prep_self_update
  tools_current
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda
  : >"$NIX_LOG"
  gotg update self
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$NIX_LOG")" = 2 ]
  grep -q "^flake update gotg catalog --flake $GOTG_LIBRARY\$" "$NIX_LOG"
  [ "$(evals)" = 1 ]
  [ "$(tail -n1 <<<"$output")" = "$(printf 'picker\t%s' "$TEST_TMP/store/gotg-ui-out")" ]
}

@test "the one evaluation asks for every root: the client, the picker, the catalog, the stream roots here, each game" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.zelda.rando rando
  mkdir -p "$TEST_TMP/moonlight"
  ln -sfn "$TEST_TMP/moonlight" "$GOTG_STATE_DIR/stream-client"
  roots_want n64.usa.zelda zelda n64.usa.zelda.rando rando
  gotg update
  [ "$status" -eq 0 ]
  [ "$(wc -l <"$NIX_LOG.args")" = 1 ]
  [ "$(jq -c .packages "$NIX_LOG.args")" = '["gotg","gotg-ui","catalog","stream-client"]' ]
  [ "$(jq -c '.games | sort' "$NIX_LOG.args")" = '["n64.usa.zelda","n64.usa.zelda.rando"]' ]
  [[ "$(jq -r .ref "$NIX_LOG.args")" == "path:$GOTG_LIBRARY" ]]
  # Moonlight moved with the others, in the same build.
  grep -- '\^out' "$NIX_LOG" | grep '/stream-client-out.drv^out' >/dev/null
  [ "$(readlink -f "$GOTG_STATE_DIR/stream-client")" = "$TEST_TMP/store/stream-client-out" ]
}

# Every game's wrapper closed over the client: a GOTG commit rebuilt all 25.
# A game's root is now its gotgRoot (lib/library.nix), the same across such a
# commit, so only the client and the picker move.
@test "after a gotg-only commit the client and the picker are built and placed, and no game" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.mario mario
  roots_want n64.usa.zelda zelda n64.usa.mario mario
  gotg update
  [ "$status" -eq 0 ]
  [ "$(grep -c -- '\^out' "$NIX_LOG")" = 1 ]
  [ "$(game_builds)" = 0 ]
  [ "$(readlink -f "$(APP_ROOT)")" = "$TEST_TMP/store/gotg-out" ]
  [ "$(readlink -f "$(UI_ROOT)")" = "$TEST_TMP/store/gotg-ui-out" ]
  [ "$(readlink -f "$(GAMES)/n64.usa.zelda")" = "$TEST_TMP/store/zelda" ]
  [[ "$stderr" == *"2 game(s) already up to date"* ]]
}

@test "an update leaves the check's answer behind it: current, for the lock it moved to, with no second evaluation" {
  prep_self_update
  tools_current
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda
  gotg update
  [ "$status" -eq 0 ]
  : >"$NIX_LOG"
  gotg update --check
  [ "$status" -eq 0 ]
  [ ! -s "$NIX_LOG" ]
  [ "$(jq -r .pending <<<"$output")" = false ]
  [ "$(jq -r .gotg.latest <<<"$output")" = ffffffff ]
  [ "$(jq -r .gotg.available <<<"$output")" = false ]
  [ "$(jq -r '.games | length' <<<"$output")" = 0 ]
  [ "$(jq -r '.want["n64.usa.zelda"]' "$(cache_file)")" = "$TEST_TMP/store/zelda" ]
}

@test "a check is one evaluation for the games and both roots" {
  root_for n64.usa.zelda zelda
  wants "$(jq -nc --arg z "$(real_root zelda)" '{"n64.usa.zelda": $z}')"
  gotg update --check
  [ "$status" -eq 0 ]
  [ "$(evals)" = 1 ]
  [ "$(jq -c .packages "$NIX_LOG.args")" = '["gotg","gotg-ui"]' ]
}

@test "an evaluation that fails whole builds each root alone, and the update still finishes" {
  prep_self_update
  root_for n64.usa.zelda zelda
  export FAIL_MATCH='^eval'
  gotg update
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"did not evaluate as a whole"* ]]
  grep -qF "build $GOTG_LIBRARY#gotg --no-link --print-out-paths" "$NIX_LOG"
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  [ "$(readlink -f "$(APP_ROOT)")" = "$TEST_TMP/store/gotg-out" ]
}

# Play roots what update expects -- the game's gotgRoot -- or the picker would
# badge every game just played as out of date. And the game is launched by
# the client that resolved it, not whatever the app root holds.
@test "play roots the game's gotgRoot from one evaluation, and hands the game its own client" {
  roots_want n64.usa.zelda zelda-root
  mkdir -p "$TEST_TMP/store/zelda-root/bin"
  printf '#!%s\necho "client: $GOTG_BIN"\n' "$SHIM_BASH" >"$TEST_TMP/store/zelda-root/bin/gotg-n64-usa-zelda"
  chmod +x "$TEST_TMP/store/zelda-root/bin/gotg-n64-usa-zelda"
  run env -u GOTG_BIN -u GOTG_SELF "$GOTG_BIN" play usa.zelda
  [ "$status" -eq 0 ]
  [ "$(evals)" = 1 ]
  grep -qF "build $TEST_TMP/store/zelda-root.drv^out -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  [ "$(readlink -f "$(GAMES)/n64.usa.zelda")" = "$TEST_TMP/store/zelda-root" ]
  [[ "$output" == *"client: "*"/bin/gotg"* ]]
  # The dev shell's client wins over the one that ran play.
  : >"$NIX_LOG"
  run env GOTG_BIN=/checkout/gotg "$GOTG_BIN" play usa.zelda
  [[ "$output" == *"client: /checkout/gotg"* ]]
}

@test "a game the evaluation says is gone is said to be gone; the catalog moved with the pin, once" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.zelda.rando rando
  roots_want n64.usa.zelda zelda n64.usa.zelda.rando gone
  : >"$NIX_LOG"
  gotg update
  [ "$status" -eq 0 ]
  [ "$(grep -c '^flake update' "$NIX_LOG")" = 1 ]
  [ "$(evals)" = 1 ]
  [[ "$stderr" == *"n64.usa.zelda.rando is no longer in the library"* ]]
  [ -e "$(GAMES)/n64.usa.zelda.rando" ]
}

@test "updating one game the evaluation says is gone moves the catalog once, and asks again" {
  root_for n64.usa.zelda zelda
  root_for n64.usa.zelda.rando rando
  roots_want n64.usa.zelda zelda n64.usa.zelda.rando gone
  gotg update n64/usa.zelda
  [ "$status" -eq 0 ]
  [ "$(grep -c '^flake update catalog --flake' "$NIX_LOG")" = 1 ]
  [ "$(evals)" = 2 ]
  [[ "$stderr" == *"n64.usa.zelda.rando is no longer in the library"* ]]
}

@test "a root the evaluation could not answer for is built alone, the old way" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.mario mario
  export EVAL_ROOTS_JSON="{\"n64.usa.zelda\": {\"error\": true}, \"n64.usa.mario\": {\"out\": \"$TEST_TMP/store/mario\", \"drv\": \"$TEST_TMP/store/mario.drv\"}}"
  gotg update
  [ "$status" -eq 0 ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  ! grep -qF "#n64.usa.mario" "$NIX_LOG"
  ! grep -- '\^out' "$NIX_LOG" | grep mario >/dev/null
}

# --- one game brought up to date -------------------------------------------------

@test "update <platform>/<id> rebuilds that game's roots, its variants with it, and no other" {
  root_for n64.usa.zelda zelda
  root_for n64.usa.zelda.rando zelda-rando
  root_for n64.usa.mario mario
  gotg update n64/usa.zelda
  [ "$status" -eq 0 ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda.rando -o $(GAMES)/n64.usa.zelda.rando" "$NIX_LOG"
  ! grep -qF "#n64.usa.mario" "$NIX_LOG"
  [[ "$stderr" == *"n64.usa.zelda: up to date"* ]]
}

@test "update of a game with no build here says so and does not fail" {
  gotg update n64/usa.zelda
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"no build here yet"* ]]
}

# --- gotg itself -----------------------------------------------------------------

prep_self_update() {
  mkdir -p "$GOTG_STATE_DIR" "$TEST_TMP/store/was-app" "$TEST_TMP/store/was-ui"
  ln -sfn "$TEST_TMP/store/was-app" "$(APP_ROOT)"
  ln -sfn "$TEST_TMP/store/was-ui" "$(UI_ROOT)"
  lock_gotg_at "aaaaaaaa"
  cp "$GOTG_LIBRARY/flake.lock" "$TEST_TMP/lock-before"
  rm -f "$GOTG_LIBRARY/flake.lock.before-update"
}

assert_untouched() {
  cmp -s "$GOTG_LIBRARY/flake.lock" "$TEST_TMP/lock-before" || { echo "lock changed: $1" >&2; return 1; }
  [ ! -e "$GOTG_LIBRARY/flake.lock.before-update" ] || { echo "backup left: $1" >&2; return 1; }
  [ "$(readlink -f "$(APP_ROOT)")" = "$TEST_TMP/store/was-app" ] || { echo "app root moved: $1" >&2; return 1; }
  [ "$(readlink -f "$(UI_ROOT)")" = "$TEST_TMP/store/was-ui" ] || { echo "ui root moved: $1" >&2; return 1; }
}

@test "update self moves the pin, builds both with nothing pointed at them, then swaps the roots" {
  prep_self_update
  gotg update self
  [ "$status" -eq 0 ]
  grep -q "^flake update gotg catalog --flake $GOTG_LIBRARY\$" "$NIX_LOG"
  grep -q "^build --keep-going --no-link --print-out-paths .*/gotg-out.drv^out .*/gotg-ui-out.drv^out" "$NIX_LOG"
  grep -q "^build $TEST_TMP/store/gotg-out -o $(APP_ROOT)\$" "$NIX_LOG"
  grep -q "^build $TEST_TMP/store/gotg-ui-out -o $(UI_ROOT)\$" "$NIX_LOG"
  [ "$(jq -r .nodes.gotg.locked.rev "$GOTG_LIBRARY/flake.lock")" = ffffffff ]
  [ "$(readlink -f "$(APP_ROOT)")" = "$TEST_TMP/store/gotg-out" ]
  [ "$(readlink -f "$(UI_ROOT)")" = "$TEST_TMP/store/gotg-ui-out" ]
  [ ! -e "$GOTG_LIBRARY/flake.lock.before-update" ]
  # No swap before every build has finished.
  [ "$(grep -n -- '--print-out-paths' "$NIX_LOG" | tail -1 | cut -d: -f1)" -lt \
    "$(grep -n -- ' -o ' "$NIX_LOG" | head -1 | cut -d: -f1)" ]
  # The last line, for the picker: where the new picker is.
  [ "$(tail -n1 <<<"$output")" = "$(printf 'picker\t%s' "$TEST_TMP/store/gotg-ui-out")" ]
}

@test "a launch with --refresh moves the pin, then runs the game again from the library" {
  prep_self_update
  mkdir -p "$TEST_TMP/store/env/bin"
  printf '#!/bin/sh\n' >"$TEST_TMP/store/env/bin/gotg-play"
  chmod +x "$TEST_TMP/store/env/bin/gotg-play"
  local catalog
  catalog="$(curl -gfsS -H "Authorization: Bearer test-token" "$GOTG_SERVICE_URL/catalog")"
  jq -n --argjson c "$catalog" --arg env "$TEST_TMP/store/env" --arg server "$GOTG_SERVICE_URL" \
    '{version: 1, server: $server, files_urls: [($c.files_url // empty)], attr: "env-n64", env: $env,
      variant: "", output: "n64.usa.zelda", game: ($c.games[] | select(.id == "usa.zelda"))}' >"$TEST_TMP/spec.json"
  gotg launch --spec "$TEST_TMP/spec.json" --refresh --version 1.1 --fast
  [ "$status" -eq 0 ]
  [ "$(jq -r .nodes.gotg.locked.rev "$GOTG_LIBRARY/flake.lock")" = ffffffff ]
  grep -q "^flake update gotg catalog --flake $GOTG_LIBRARY\$" "$NIX_LOG"
  [ "$(tail -n1 "$NIX_LOG")" = "run $GOTG_LIBRARY#n64.usa.zelda -- --version 1.1 --fast" ]
  [[ "$output" == *"ran: run $GOTG_LIBRARY#n64.usa.zelda"* ]]
}

@test "update self that fails at any step leaves the lock and both roots as they were" {
  local p
  for p in '^flake update' '\^out' "^build $TEST_TMP/store/gotg-out -o" "^build $TEST_TMP/store/gotg-ui-out -o"; do
    prep_self_update
    export FAIL_MATCH="$p"
    gotg update self
    [ "$status" -ne 0 ] || { echo "succeeded despite refusing: $p" >&2; return 1; }
    [[ "$stderr" == *"nothing was changed"* ]] || { echo "no restore message: $p" >&2; return 1; }
    assert_untouched "$p"
  done
}

@test "update self refuses a library it cannot write" {
  export GOTG_LIBRARY="/nix/store/zzzz-library"
  gotg update self
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"cannot be moved from here"* ]]
  [ ! -e "$NIX_LOG" ]
}

@test "update self with no lock file says so rather than dying on cp" {
  rm -f "$GOTG_LIBRARY/flake.lock"
  gotg update self
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no flake.lock"* ]]
  [ ! -e "$GOTG_LIBRARY/flake.lock.before-update" ]
}

@test "update with nothing named moves the pin first, then rebuilds gotg, the picker and the games from it" {
  prep_self_update
  root_for n64.usa.zelda old-zelda
  gotg update
  [ "$status" -eq 0 ]
  grep -q "^flake update gotg catalog --flake $GOTG_LIBRARY\$" "$NIX_LOG"
  [ "$(jq -r .nodes.gotg.locked.rev "$GOTG_LIBRARY/flake.lock")" = ffffffff ]
  [ "$(grep -n '^flake update' "$NIX_LOG" | cut -d: -f1)" -lt "$(grep -n '^build' "$NIX_LOG" | head -1 | cut -d: -f1)" ]
  [ "$(readlink -f "$(APP_ROOT)")" = "$TEST_TMP/store/gotg-out" ]
  [ "$(readlink -f "$(UI_ROOT)")" = "$TEST_TMP/store/gotg-ui-out" ]
  grep -qF "build $GOTG_LIBRARY#n64.usa.zelda -o $(GAMES)/n64.usa.zelda" "$NIX_LOG"
  [[ "$output" != *picker* ]]
}

@test "update of a library in the store moves no pin and rebuilds what it pins" {
  export GOTG_LIBRARY="/nix/store/zzzz-library"
  gotg update
  [ "$status" -eq 0 ]
  ! grep -q '^flake update' "$NIX_LOG"
  [ "$(evals)" = 1 ]
  grep -qF "build $TEST_TMP/store/gotg-out -o $(APP_ROOT)" "$NIX_LOG"
  grep -qF "build $TEST_TMP/store/gotg-ui-out -o $(UI_ROOT)" "$NIX_LOG"
}

@test "update with an argument it does not know says its usage" {
  gotg update --frobnicate
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"usage: gotg update"* ]]
}

# A Deck's idle timer suspended one mid-build. The stand-in only records.
record_inhibit() {
  export INHIBIT_CALLS="$TEST_TMP/inhibit-calls" GOTG_INHIBIT_BIN="$TEST_TMP/bin/systemd-inhibit"
  mkdir -p "$TEST_TMP/bin"
  printf '#!%s\nprintf "%%s\\n" "$*" >>%q\n' "$(command -v bash)" "$INHIBIT_CALLS" >"$GOTG_INHIBIT_BIN"
  chmod +x "$GOTG_INHIBIT_BIN"
}

@test "an update holds idle and sleep off while it builds; a check does not" {
  record_inhibit
  prep_self_update
  gotg update self
  [ "$status" -eq 0 ]
  wait_for 2 test -s "$INHIBIT_CALLS"
  [[ "$(cat "$INHIBIT_CALLS")" == "--what=idle:sleep "*"--mode=block tail --pid="* ]]
  : >"$INHIBIT_CALLS"
  gotg update --check
  sleep 0.2 # lint: sleep-ok a hold must not start; this is how long it is given
  [ ! -s "$INHIBIT_CALLS" ]
}

@test "an update under the installer leaves the hold to it" {
  record_inhibit
  prep_self_update
  GOTG_AWAKE=1 gotg update self
  [ "$status" -eq 0 ]
  sleep 0.2 # lint: sleep-ok a hold must not start; this is how long it is given
  [ ! -e "$INHIBIT_CALLS" ]
}

# --- the branch a library follows (docs/ci-flow.md) -------------------------------

@test "a library following development asks development's head, and is behind it" {
  jq '.nodes.gotg.original.ref = "development"' "$GOTG_LIBRARY/flake.lock" >"$TEST_TMP/l" && mv "$TEST_TMP/l" "$GOTG_LIBRARY/flake.lock"
  export LIBRARY_LATEST="bbbbbbbb"
  gotg update --check
  [ "$status" -eq 0 ]
  grep -qx "flake metadata --refresh --json github:dscrawford/GamesOnTheGo/development" "$NIX_LOG"
  [ "$(jq -r .gotg.url <<<"$output")" = github:dscrawford/GamesOnTheGo/development ]
  [ "$(jq -r .gotg.behind <<<"$output")" = true ]
}

@test "library --branch points the library at that branch and updates to it; bare, it says which" {
  printf '{\n  inputs.gotg.url = "github:dscrawford/GamesOnTheGo";\n}\n' >"$GOTG_LIBRARY/flake.nix"
  gotg library --branch
  [ "$output" = "the repository's default branch" ]
  prep_self_update
  tools_current
  : >"$NIX_LOG"
  gotg library --branch development
  [ "$status" -eq 0 ]
  grep -qF 'inputs.gotg.url = "github:dscrawford/GamesOnTheGo/development";' "$GOTG_LIBRARY/flake.nix"
  grep -q "^flake update gotg catalog --flake $GOTG_LIBRARY\$" "$NIX_LOG"
  gotg library --branch
  [ "$output" = development ]
  # And back: the ref is replaced, not appended to.
  gotg library --branch master
  grep -qF 'inputs.gotg.url = "github:dscrawford/GamesOnTheGo/master";' "$GOTG_LIBRARY/flake.nix"
}

# --- GOTG from the server's /source (the repository is private) -------------------

lock_source_at() {
  jq -n --arg rev "$1" '{nodes: {gotg: {original: {type: "tarball", url: "https://gotg.example/source/HEAD"},
                                       locked: {type: "tarball", rev: $rev, url: "https://gotg.example/source/\($rev).tar.gz"}}}}' \
    >"$GOTG_LIBRARY/flake.lock"
}

# A curl for service_curl that answers (or refuses) and records what it was asked.
source_curl() {
  printf '#!%s\ncat >/dev/null\nprintf "%%s\\n" "$*" >>"%s/curl-calls"\nexit %s\n' "$BASH" "$TEST_TMP" "$1" >"$TEST_TMP/curl"
  chmod +x "$TEST_TMP/curl"
  export GOTG_CURL="$TEST_TMP/curl"
}

@test "a library on the server's /source asks it for the head, and a lock behind it is behind" {
  lock_source_at "aaaaaaaa"
  export LIBRARY_LATEST="bbbbbbbb"
  gotg update --check
  [ "$status" -eq 0 ]
  grep -qx "flake metadata --refresh --json tarball+https://gotg.example/source/HEAD" "$NIX_LOG"
  [ "$(jq -r .gotg.url <<<"$output")" = tarball+https://gotg.example/source/HEAD ]
  [ "$(jq -r .gotg.behind <<<"$output")" = true ]
}

@test "library --branch moves a /source library's branch; HEAD is the default branch" {
  printf '{\n  inputs.gotg.url = "tarball+https://gotg.example/source/HEAD";\n}\n' >"$GOTG_LIBRARY/flake.nix"
  gotg library --branch
  [ "$output" = "the repository's default branch" ]
  prep_self_update
  tools_current
  gotg library --branch development
  [ "$status" -eq 0 ]
  grep -qF 'inputs.gotg.url = "tarball+https://gotg.example/source/development";' "$GOTG_LIBRARY/flake.nix"
  gotg library --branch
  [ "$output" = development ]
}

@test "an update moves a GitHub library to its server's /source, keeping the branch" {
  printf '{\n  inputs.gotg.url = "github:dscrawford/GamesOnTheGo/development";\n  server = "https://gotg.example";\n}\n' \
    >"$GOTG_LIBRARY/flake.nix"
  source_curl 0
  prep_self_update
  tools_current
  gotg update self
  [ "$status" -eq 0 ]
  grep -qF 'inputs.gotg.url = "tarball+https://gotg.example/source/development";' "$GOTG_LIBRARY/flake.nix"
  grep -q "https://gotg.example/source/development" "$TEST_TMP/curl-calls"
}

@test "the move to /source points this user's Nix at the netrc, with no new login" {
  # Logged in before /source, beside root's /etc/nix/netrc: login only
  # warned then, and a plain `nix flake update` would 401 after the move.
  printf '{\n  inputs.gotg.url = "github:dscrawford/GamesOnTheGo";\n  server = "https://gotg.example";\n}\n' \
    >"$GOTG_LIBRARY/flake.nix"
  : >"$TEST_TMP/generated-netrc"
  export GOTG_SYSTEM_NETRC="$TEST_TMP/system-netrc"
  ln -s "$TEST_TMP/generated-netrc" "$GOTG_SYSTEM_NETRC"
  source_curl 0
  prep_self_update
  tools_current
  gotg update self
  [ "$status" -eq 0 ]
  grep -qx "netrc-file = $GOTG_CONFIG_DIR/netrc" "$XDG_CONFIG_HOME/nix/nix.conf"
  grep -qx "machine gotg.example login gotg password $(jq -r .token "$GOTG_CONFIG_DIR/api.json")" "$GOTG_CONFIG_DIR/netrc"
}

@test "GOTG_KEEP_GITHUB=1 leaves a GitHub library as it is" {
  printf '{\n  inputs.gotg.url = "github:dscrawford/GamesOnTheGo";\n  server = "https://gotg.example";\n}\n' \
    >"$GOTG_LIBRARY/flake.nix"
  cp "$GOTG_LIBRARY/flake.nix" "$TEST_TMP/flake-before"
  source_curl 0
  prep_self_update
  tools_current
  GOTG_KEEP_GITHUB=1 gotg update self
  [ "$status" -eq 0 ]
  cmp "$GOTG_LIBRARY/flake.nix" "$TEST_TMP/flake-before"
  [ ! -e "$TEST_TMP/curl-calls" ]
}

@test "a server with no /source yet leaves a GitHub library as it is" {
  printf '{\n  inputs.gotg.url = "github:dscrawford/GamesOnTheGo";\n  server = "https://gotg.example";\n}\n' \
    >"$GOTG_LIBRARY/flake.nix"
  cp "$GOTG_LIBRARY/flake.nix" "$TEST_TMP/flake-before"
  source_curl 22
  prep_self_update
  tools_current
  gotg update self
  [ "$status" -eq 0 ]
  cmp "$GOTG_LIBRARY/flake.nix" "$TEST_TMP/flake-before"
}

@test "library --branch refuses a name github: cannot take, and a url it does not recognise" {
  printf '{ inputs.gotg.url = "github:dscrawford/GamesOnTheGo"; }\n' >"$GOTG_LIBRARY/flake.nix"
  gotg library --branch feat/x
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"not a branch name"* ]]
  printf '{ inputs.gotg.url = "path:/src/gotg"; }\n' >"$GOTG_LIBRARY/flake.nix"
  gotg library --branch development
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"set its gotg.url by hand"* ]]
  grep -qF 'path:/src/gotg' "$GOTG_LIBRARY/flake.nix"
}

@test "update self refreshes the picker's Steam artwork with the client it placed" {
  prep_self_update
  make_stub "$TEST_TMP/store/gotg-out/bin/gotg" 'printf "%s\n" "$*" >"'"$TEST_TMP"'/new-client.log"'
  gotg update self
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMP/new-client.log")" = "steam art picker --if-present" ]
}

# --- what updates leave behind (clean.sh) ---------------------------------------

PREV() { printf '%s/prev' "$GOTG_STATE_DIR"; }
kept_for() { awk -F'\t' -v k="$1" '$1 == k { print $2 }' "$(PREV)/index.tsv"; }
store_has() { [ -e "$TEST_TMP/store/$1" ]; }

@test "an update keeps the build each root had as its previous one, and deletes nothing yet" {
  prep_self_update
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  gotg update
  [ "$status" -eq 0 ]
  [ "$(readlink -f "$(GAMES)/n64.usa.zelda")" = "$(real_root zelda-2)" ]
  [ "$(kept_for games/n64.usa.zelda)" = "$(real_root zelda)" ]
  [ "$(kept_for gotg)" = "$(real_root was-app)" ]
  [ "$(kept_for gotg-ui)" = "$(real_root was-ui)" ]
  # Each kept build is a root of its own, all made by one nix call.
  local link
  link="$(awk -F'\t' '$1 == "games/n64.usa.zelda" { print $3 }' "$(PREV)/index.tsv")"
  [ "$(readlink "$link")" = "$(real_root zelda)" ]
  [ "$(grep -c "^build .* -o $(PREV)/roots/" "$NIX_LOG")" = 1 ]
  store_has zelda
  [ ! -e "$NIX_LOG.deleted" ]
}

@test "the next update lets the one before go: deleted with what only it used, and nothing else" {
  prep_self_update
  mkdir -p "$TEST_TMP/store/emu-old" "$TEST_TMP/store/emu-shared" "$TEST_TMP/store/someone-elses"
  printf '%s\n' "$(real_root emu-old)" "$(real_root emu-shared)" >"$(real_root zelda).refs"
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  gotg update
  [ "$status" -eq 0 ]
  printf '%s\n' "$(real_root emu-shared)" >"$(real_root zelda-3).refs"
  roots_want n64.usa.zelda zelda-3
  gotg update
  [ "$status" -eq 0 ]
  [ "$(kept_for games/n64.usa.zelda)" = "$(real_root zelda-2)" ]
  store_has zelda-2
  ! store_has zelda
  ! store_has emu-old
  store_has emu-shared
  store_has someone-elses
  [ "$(sort "$NIX_LOG.deleted")" = "$(printf '%s\n' "$(real_root emu-old)" "$(real_root zelda)")" ]
  [[ "$stderr" == *"deleted 2 old store path(s), 2.0 MiB"* ]]
  [ ! -s "$(PREV)/pending" ]
}

@test "an update where nothing moved asks nix-store nothing" {
  prep_self_update
  tools_current
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda
  gotg update
  [ "$status" -eq 0 ]
  [ ! -e "$NIX_LOG.store" ]
  [ ! -e "$(PREV)/index.tsv" ]
}

@test "clean_after_update false in the config leaves old builds as updates always did" {
  prep_self_update
  printf '{"clean_after_update": false}' >"$GOTG_CONFIG_FILE"
  chmod 600 "$GOTG_CONFIG_FILE"
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  gotg update
  [ "$status" -eq 0 ]
  [ ! -e "$(PREV)" ]
  [ ! -e "$NIX_LOG.store" ]
}

@test "with a game running nothing is deleted, and gotg clean deletes it afterwards" {
  prep_self_update
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  gotg update
  roots_want n64.usa.zelda zelda-3
  mkdir -p "$GOTG_STATE_DIR/locks"
  (
    exec 9>"$GOTG_STATE_DIR/locks/playing.lock"
    flock -s 9
    : >"$TEST_TMP/playing"
    exec sleep 30
  ) &
  local game=$!
  wait_for 5 test -e "$TEST_TMP/playing"
  gotg update
  kill "$game"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"a game is running"* ]]
  store_has zelda
  grep -qxF "$(real_root zelda)" "$(PREV)/pending"
  gotg clean
  [ "$status" -eq 0 ]
  ! store_has zelda
}

@test "clean --prev --dry-run lists the previous builds and deletes nothing; clean --prev deletes them" {
  prep_self_update
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  gotg update
  gotg clean --prev --dry-run
  [ "$status" -eq 0 ]
  [[ "$output" == *"$(real_root zelda)"* ]]
  [[ "$stderr" == *"would let go of 3 build(s)"* ]]
  store_has zelda
  [ "$(kept_for games/n64.usa.zelda)" = "$(real_root zelda)" ]
  gotg clean --prev
  [ "$status" -eq 0 ]
  ! store_has zelda
  ! store_has was-app
  store_has zelda-2
  [ ! -s "$(PREV)/index.tsv" ]
}

@test "clean --gone removes the builds of games the last update found gone, and only those" {
  prep_self_update
  root_for n64.usa.zelda zelda
  root_for n64.usa.zelda.rando rando
  roots_want n64.usa.zelda zelda n64.usa.zelda.rando gone
  gotg update
  [ "$status" -eq 0 ]
  [ -e "$(GAMES)/n64.usa.zelda.rando" ]
  gotg clean --gone
  [ "$status" -eq 0 ]
  [ ! -e "$(GAMES)/n64.usa.zelda.rando" ]
  ! store_has rando
  [ -e "$(GAMES)/n64.usa.zelda" ]
  store_has zelda
}

@test "clean with nothing let go says so and asks nix nothing" {
  gotg clean
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"nothing to clean"* ]]
  [ ! -e "$NIX_LOG.store" ]
}

@test "while a stream is hosted nothing is deleted either" {
  prep_self_update
  root_for n64.usa.zelda zelda
  roots_want n64.usa.zelda zelda-2
  gotg update
  export GOTG_STREAM_FILE="$TEST_TMP/stream.json" GOTG_STREAM_SESSION_BIN="$TEST_TMP/bin/gotg-stream-session"
  echo '{}' >"$GOTG_STREAM_FILE"
  make_stub "$GOTG_STREAM_SESSION_BIN" 'echo "{\"id\": \"s1\"}"'
  roots_want n64.usa.zelda zelda-3
  gotg update
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"a stream is being hosted"* ]]
  store_has zelda
  rm -f "$GOTG_STREAM_FILE"
  gotg clean
  ! store_has zelda
}

@test "update self says it is done first: the deletion is detached, so the picker restarts without waiting on it" {
  prep_self_update
  roots_want
  gotg update self
  export EVAL_APPS_JSON="{\"gotg\": \"$TEST_TMP/store/app-3\", \"ui\": \"$TEST_TMP/store/ui-3\"}"
  export GOTG_CLEAN_DETACH=1 GOTG_SETSID="$TEST_TMP/bin/setsid"
  make_stub "$GOTG_SETSID" 'printf "%s\n" "$*" >>"'"$TEST_TMP"'/setsid.log"'
  gotg update self
  [ "$status" -eq 0 ]
  [[ "$(cat "$TEST_TMP/setsid.log")" == "-f "*"/bin/gotg clean" ]]
  [ ! -e "$NIX_LOG.store" ]
  [ "$(tail -n1 <<<"$output")" = "$(printf 'picker\t%s' "$TEST_TMP/store/ui-3")" ]
}
