#!/usr/bin/env bats
# Warming the service's art cache: `gotg admin art warm`.
#
# The trade this makes is the reason it exists. One run resolves the whole
# catalog slowly, against the upstreams, and writes every answer — including
# every "nobody has this" — to the service. After that a grid on any machine
# is a download from us, and SteamGridDB hears from nobody.
#
# Which puts the weight of these tests on the misses. A miss is permanent and
# fleet-wide: written when an upstream really said no, it saves thousands of
# pointless questions, and written because the network hiccuped it blanks a
# tile for everybody, forever.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  write_api_config
  start_sgdb
  start_libretro
  export GOTG_STEAMGRIDDB_URL="$SGDB_URL"
  export GOTG_LIBRETRO_URL="$LIBRETRO_URL"
  export GOTG_INDEX_TOKEN="index-token"
}

teardown() {
  stop_sgdb
  stop_libretro
  stop_saves_service
}

start_sgdb() {
  SGDB_PORT="$(pick_port)"
  python3 "$BATS_TEST_DIRNAME/mock_steamgriddb.py" "$SGDB_PORT" "$@" &
  SGDB_PID=$!
  export SGDB_URL="http://127.0.0.1:$SGDB_PORT"
  wait_for 5 curl -s -o /dev/null "$SGDB_URL/img/probe" && return 0
  echo "mock steamgriddb did not start" >&2
  return 1
}

stop_sgdb() { [[ -n "${SGDB_PID:-}" ]] && kill "$SGDB_PID" 2>/dev/null || true; }

start_libretro() {
  LIBRETRO_PORT="$(pick_port)"
  python3 "$BATS_TEST_DIRNAME/mock_libretro.py" "$LIBRETRO_PORT" "$@" &
  LIBRETRO_PID=$!
  export LIBRETRO_URL="http://127.0.0.1:$LIBRETRO_PORT"
  export GOTG_LIBRETRO_GITHUB_API="$LIBRETRO_URL" GOTG_LIBRETRO_GITHUB_RAW="$LIBRETRO_URL"
  wait_for 5 curl -s -o /dev/null "$LIBRETRO_URL/" && return 0
  echo "mock libretro did not start" >&2
  return 1
}

stop_libretro() { [[ -n "${LIBRETRO_PID:-}" ]] && kill "$LIBRETRO_PID" 2>/dev/null || true; }

restart_sgdb() {
  stop_sgdb
  start_sgdb "$@"
  export GOTG_STEAMGRIDDB_URL="$SGDB_URL"
}

restart_libretro() {
  stop_libretro
  start_libretro "$@"
  export GOTG_LIBRETRO_URL="$LIBRETRO_URL"
}

# Reading art back the way a client's grid does: the ordinary api.json token.
client_art() {
  curl -sS -o "$2" -w '%{http_code}' -H "Authorization: Bearer test-token" \
    "$GOTG_SERVICE_URL/art/$1"
}

warm() { run "$GOTG_BIN" admin art warm --rate 0 "$@"; }
# One field of the run's tally, which is its last line: progress and a dry
# run's summary go to stderr ahead of it.
tally() { jq -r ".$1" <<<"$(tail -n1 <<<"$output")"; }

@test "a warm run fills the service with a picture the grid can download" {
  add_game n64 usa.some_game.z64 "rom" "Some Game"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.art' <<<"$output")" = "1" ]

  code="$(client_art n64/usa.some_game "$TEST_TMP/tile")"
  [ "$code" = "200" ]
  # A real picture, not an error page: the service only stores what has an
  # image's magic bytes.
  run python3 -c "import sys; sys.exit(0 if open(sys.argv[1],'rb').read(8) == b'\x89PNG\r\n\x1a\n' else 1)" "$TEST_TMP/tile"
  [ "$status" -eq 0 ]
}

@test "a picture shipped with the client is used before any upstream" {
  restart_sgdb --no-match
  add_member_game n64 usa.mario_party_trinity "Mario Party Trinity" composite '[]'
  warm
  [ "$status" -eq 0 ]
  [ "$(tally art)" = "1" ]

  code="$(client_art n64/usa.mario_party_trinity "$TEST_TMP/tile")"
  [ "$code" = "200" ]
  root="$(cd "$(dirname "$GOTG_BIN")/../share/gotg" 2>/dev/null && pwd)" ||
    root="$(cd "$(dirname "$GOTG_BIN")/.." && pwd)"
  cmp "$TEST_TMP/tile" "$root/steam/art/n64/usa.mario_party_trinity.jpg"
}

@test "a game nothing has art for is written down as a miss" {
  restart_sgdb --no-match
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.misses' <<<"$output")" = "1" ]

  code="$(client_art n64/usa.obscure_game "$TEST_TMP/tile")"
  [ "$code" = "404" ]
  # "miss" and "absent" are different answers: one stops a client asking, the
  # other only means nobody has looked yet.
  run curl -sS -D - -o /dev/null -H "Authorization: Bearer test-token" \
    "$GOTG_SERVICE_URL/art/n64/usa.obscure_game"
  [[ "$output" == *"X-Gotg-Art: miss"* ]]
}

@test "an upstream that could not be reached is never recorded as a miss" {
  # The failure that would poison the cache for the whole fleet.
  stop_sgdb
  export GOTG_STEAMGRIDDB_URL="http://127.0.0.1:$(pick_port)"
  restart_libretro --empty --no-github
  add_game n64 usa.unlucky_game.z64 "rom" "Unlucky Game"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.deferred' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "0" ]

  run curl -sS -D - -o /dev/null -H "Authorization: Bearer test-token" \
    "$GOTG_SERVICE_URL/art/n64/usa.unlucky_game"
  [[ "$output" == *"X-Gotg-Art: absent"* ]]
}

@test "an empty libretro listing is never recorded as a miss" {
  # Seen 2026-12: libretro served pages with no names; every game read as "no match".
  restart_sgdb --no-match
  restart_libretro --empty --no-github
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.deferred' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "0" ]
}

@test "a matched box that would not download is never recorded as a miss" {
  restart_sgdb --no-match
  restart_libretro --no-boxes --no-github
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.deferred' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "0" ]
}

@test "a server that 404s everything warms from GitHub instead" {
  # 2026-12-17: thumbnails.libretro.com answered 404 to every listing and box.
  restart_sgdb --no-match
  restart_libretro --down
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.art' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "1" ]
  [ "$(jq -r '.deferred' <<<"$output")" = "0" ]
}

@test "the server and GitHub both failing is a deferral, never a miss" {
  restart_sgdb --no-match
  restart_libretro --down --no-github
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  warm
  [ "$status" -eq 0 ]
  [ "$(jq -r '.deferred' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "0" ]
}

@test "--verbose says why a game was deferred" {
  restart_sgdb --no-match
  restart_libretro --down --no-github
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  warm --verbose
  [ "$status" -eq 0 ]
  [[ "$output" == *"n64/usa.super_mario_64: deferred (steamgriddb: no match; libretro: libretro unreachable: HTTP Error 404"*"GitHub: HTTP Error 403"* ]]
}

@test "giving up says what the last one could not get past" {
  restart_sgdb --no-match
  restart_libretro --down --no-github
  for i in $(seq 10); do add_game n64 "usa.game_$i.z64" "rom" "Game $i"; done
  warm
  [[ "$output" == *"giving up after 10 in a row that could not be answered; the last: steamgriddb: no match; libretro: libretro unreachable"* ]]
}

@test "--retry-misses asks again about misses and keeps the pictures" {
  restart_sgdb --no-match
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  warm
  [ "$(jq -r '.art' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "1" ]

  warm --retry-misses --dry-run
  [[ "$output" == *"would warm 1 of 2"* ]]
  warm --retry-misses
  [ "$(jq -r '.known' <<<"$output")" = "2" ]
  [ "$(jq -r '.retrying' <<<"$output")" = "1" ]
  [ "$(jq -r '.misses' <<<"$output")" = "1" ]
}

@test "a miss older than --retry-misses-after is asked again, a fresh one is not" {
  restart_sgdb --no-match
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  add_game n64 usa.other_obscure_game.z64 "rom" "Other Obscure Game"
  warm
  [ "$(tally misses)" = "2" ]

  # Written during an outage weeks ago: exactly the miss that may be wrong.
  touch -d '40 days ago' "$TEST_TMP/service-art/n64/usa.obscure_game.miss"
  warm --dry-run
  [ "$(tally retrying)" = "1" ]
  warm --retry-misses-after 60 --dry-run
  [ "$(tally retrying)" = "0" ]
  warm --retry-misses-after 0 --dry-run
  [ "$(tally backlog)" = "0" ]

  warm
  [ "$(tally misses)" = "1" ]
  # Asked again and still nothing: the miss is fresh now, so the next run leaves it.
  warm --dry-run
  [ "$(tally backlog)" = "0" ]
}

@test "untried games go before old misses, and the oldest miss first" {
  restart_sgdb --no-match
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  add_game n64 usa.other_obscure_game.z64 "rom" "Other Obscure Game"
  warm
  touch -d '90 days ago' "$TEST_TMP/service-art/n64/usa.other_obscure_game.miss"
  touch -d '40 days ago' "$TEST_TMP/service-art/n64/usa.obscure_game.miss"
  add_game n64 usa.brand_new_game.z64 "rom" "Brand New Game"
  warm --limit 2 --verbose
  [ "$(tally backlog)" = "3" ]
  [[ "$output" == *"1/2 n64/usa.brand_new_game"* ]]
  [[ "$output" == *"2/2 n64/usa.other_obscure_game"* ]]
}

@test "the tally says how much is left, not just this run's share" {
  add_game n64 usa.game_one.z64 "rom" "Game One"
  add_game n64 usa.game_two.z64 "rom" "Game Two"
  add_game n64 usa.game_three.z64 "rom" "Game Three"
  warm --limit 1
  [ "$(tally backlog)" = "3" ]
  [ "$(tally known)" = "0" ]
  warm --limit 1
  [ "$(tally backlog)" = "2" ]
  [ "$(tally known)" = "1" ]
}

@test "a compilation SteamGridDB does not know is found under its first game" {
  restart_sgdb --no-match
  add_game n64 eur.2in1_pony_stable_3d_fruit_farm_3d.z64 "rom" "2in1 - Pony Stable 3D + Fruit Farm 3D"
  warm
  [ "$(tally art)" = "1" ]
}

@test "--catalog-service reads the catalog from there, not from --service" {
  add_game n64 usa.some_game.z64 "rom" "Some Game"
  # The SteamGridDB stand-in has no /catalog: asking it is what must fail.
  warm --catalog-service "$SGDB_URL"
  [ "$status" -ne 0 ]
  [[ "$output" == *"would not give its catalog"* ]]
  warm --catalog-service "$GOTG_SERVICE_URL"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.art' <<<"$output")" = "1" ]
}

@test "a second run asks about nothing it already knows" {
  add_game n64 usa.some_game.z64 "rom" "Some Game"
  warm
  [ "$(jq -r '.art' <<<"$output")" = "1" ]
  warm
  [ "$(jq -r '.known' <<<"$output")" = "1" ]
  [ "$(jq -r '.art' <<<"$output")" = "0" ]
}

@test "--limit turns a long warm into a short one" {
  add_game n64 usa.game_one.z64 "rom" "Game One"
  add_game n64 usa.game_two.z64 "rom" "Game Two"
  warm --limit 1
  [ "$(jq -r '.art' <<<"$output")" = "1" ]
}

@test "--dry-run asks nobody anything" {
  add_game n64 usa.some_game.z64 "rom" "Some Game"
  warm --dry-run
  [ "$status" -eq 0 ]
  code="$(client_art n64/usa.some_game "$TEST_TMP/tile")"
  [ "$code" = "404" ]
}

@test "warming needs the index token, not a client's" {
  add_game n64 usa.some_game.z64 "rom" "Some Game"
  GOTG_INDEX_TOKEN="" run "$GOTG_BIN" admin art warm --rate 0
  [ "$status" -ne 0 ]
  [[ "$output" == *"GOTG_INDEX_TOKEN"* ]]
}

@test "a client token cannot put a picture in the cache" {
  printf '\x89PNG\r\n\x1a\n' >"$TEST_TMP/pic.png"
  run curl -sS -o /dev/null -w '%{http_code}' -X PUT \
    -H "Authorization: Bearer test-token" --data-binary @"$TEST_TMP/pic.png" \
    "$GOTG_SERVICE_URL/art/n64/usa.some_game"
  [ "$output" = "403" ]
}

@test "status says, per platform, what has art, what missed and what nobody asked" {
  restart_sgdb --no-match
  add_game n64 usa.super_mario_64.z64 "rom" "Super Mario 64"
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  warm
  add_game nds usa.new_platform_game.nds "rom" "New Platform Game"
  run "$GOTG_BIN" admin art status
  [ "$status" -eq 0 ]
  [[ "$(grep '^platform' <<<"$output")" == *"never asked"* ]]
  [ "$(awk '$1 == "n64" {print $2, $3, $4, $5}' <<<"$output")" = "2 1 1 0" ]
  [ "$(awk '$1 == "nds" {print $2, $3, $4, $5}' <<<"$output")" = "1 0 0 1" ]
  [ "$(awk '$1 == "total" {print $2, $3, $4, $5}' <<<"$output")" = "3 1 1 1" ]
}

# --- curating, because the cache is the source of truth ----------------------
#
# One answer per game, held in one place and drawn by every grid — which makes
# a wrong answer wrong everywhere, and fixable in exactly one place.

curate() { run "$GOTG_BIN" admin art "$@"; }

@test "search asks SteamGridDB through the service and reports the matches" {
  curate search "Some Game"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.[0].name' <<<"$output")" = "The Top Match" ]
}

@test "search can list the assets behind a match" {
  curate search "Some Game" --assets 2
  [ "$status" -eq 0 ]
  [ "$(jq -r '[.[0].assets[].url] | length' <<<"$output")" -gt 0 ]
}

@test "an admin can put the right picture in for everybody" {
  add_game n64 usa.some_game.z64 "rom" "Some Game"
  printf '\x89PNG\r\n\x1a\nhand-picked' >"$TEST_TMP/pick.png"
  curate set n64/usa.some_game "$TEST_TMP/pick.png"
  [ "$status" -eq 0 ]

  code="$(client_art n64/usa.some_game "$TEST_TMP/tile")"
  [ "$code" = "200" ]
  run cmp -s "$TEST_TMP/tile" "$TEST_TMP/pick.png"
  [ "$status" -eq 0 ]
}

@test "a hand-picked file that is not a picture is refused before the wire" {
  printf 'not a picture' >"$TEST_TMP/nope.txt"
  curate set n64/usa.some_game "$TEST_TMP/nope.txt"
  [ "$status" -ne 0 ]
  [[ "$output" == *"not a png, jpeg or webp"* ]]
}

@test "an admin can record a miss on a game whose only matches are wrong" {
  curate miss n64/usa.some_game
  [ "$status" -eq 0 ]
  run curl -sS -D - -o /dev/null -H "Authorization: Bearer test-token" \
    "$GOTG_SERVICE_URL/art/n64/usa.some_game"
  [[ "$output" == *"X-Gotg-Art: miss"* ]]
}

@test "show tells a held picture from the two kinds of nothing" {
  curate show n64/usa.some_game
  [ "$(jq -r '.miss' <<<"$output")" = "false" ]

  curate miss n64/usa.some_game
  curate show n64/usa.some_game
  [ "$(jq -r '.miss' <<<"$output")" = "true" ]

  printf '\x89PNG\r\n\x1a\npic' >"$TEST_TMP/pick.png"
  curate set n64/usa.some_game "$TEST_TMP/pick.png"
  curate show n64/usa.some_game
  [ "$(jq -r '.held' <<<"$output")" = "n64/usa.some_game" ]
}

@test "forgetting a bad answer lets the next warm look again" {
  restart_sgdb --no-match
  add_game n64 usa.obscure_game.z64 "rom" "Obscure Game"
  warm
  [ "$(jq -r '.misses' <<<"$output")" = "1" ]

  curate forget n64/usa.obscure_game
  [ "$status" -eq 0 ]
  warm --dry-run
  [[ "$output" == *"would warm 1 of"* ]]
}

@test "curating needs the index token" {
  GOTG_INDEX_TOKEN="" run "$GOTG_BIN" admin art show n64/usa.some_game
  [ "$status" -ne 0 ]
  [[ "$output" == *"GOTG_INDEX_TOKEN"* ]]
}
