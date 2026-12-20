#!/usr/bin/env bats
# Runs one warm scenario and writes the terminal session to $CAPTURE.
bats_require_minimum_version 1.5.0
load helper
setup() {
  setup_env; start_saves_service; write_api_config
  SGDB_PORT="$(pick_port)"; python3 "$BATS_TEST_DIRNAME/mock_steamgriddb.py" "$SGDB_PORT" --no-match & SGDB_PID=$!
  LR_PORT="$(pick_port)"; python3 "$BATS_TEST_DIRNAME/mock_libretro.py" "$LR_PORT" & LR_PID=$!
  export GOTG_STEAMGRIDDB_URL="http://127.0.0.1:$SGDB_PORT" GOTG_LIBRETRO_URL="http://127.0.0.1:$LR_PORT"
  export GOTG_LIBRETRO_GITHUB_API="$GOTG_LIBRETRO_URL" GOTG_LIBRETRO_GITHUB_RAW="$GOTG_LIBRETRO_URL" GOTG_INDEX_TOKEN=index-token
  wait_for 5 curl -s -o /dev/null "$GOTG_LIBRETRO_URL/"; wait_for 5 curl -s -o /dev/null "$GOTG_STEAMGRIDDB_URL/img/probe"
}
teardown() { kill "$SGDB_PID" "$LR_PID" 2>/dev/null; stop_saves_service; }
say() { printf '$ %s\n' "$*" >>"$CAPTURE"; "$@" 2>&1 | sed "s|$GOTG_SERVICE_URL|<service>|g" >>"$CAPTURE"; }
@test "capture" {
  : >"$CAPTURE"
  add_game n64 eur.2in1_pony_stable_3d_fruit_farm_3d.z64 rom "2in1 - Pony Stable 3D + Fruit Farm 3D"
  add_game n64 jpn.ganbare_goemon_neo_momoyama_bakufu_dance.z64 rom "Ganbare Goemon - Neo Momoyama Bakufu Dance"
  add_game n64 usa.obscure_game.z64 rom "Obscure Game"
  add_game n64 usa.game_one.z64 rom "Game One"
  add_game n64 usa.game_two.z64 rom "Game Two"
  say "$GOTG_BIN" admin art warm --rate 0 --limit 3 --verbose
  printf '\n# the misses are 40 days old now (written during an outage, say)\n' >>"$CAPTURE"
  for f in "$TEST_TMP"/service-art/n64/*.miss; do touch -d '40 days ago' "$f"; done
  say "$GOTG_BIN" admin art warm --rate 0 --verbose
}
