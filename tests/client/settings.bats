#!/usr/bin/env bats
# `gotg settings`: the overlay's remembered choices, per machine and display,
# console and game (src/client/lib/cmd-settings.sh).

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  export GOTG_MACHINE=deck GOTG_EXTERNAL_DISPLAY=0
  table="$TEST_TMP/settings.json"
  cat >"$table" <<'EOF'
{"rows": [
  {"id": "video.scaler", "section": "Video", "label": "Scaling", "default": "auto",
   "choices": [{"value": "auto"}, {"value": "fit"}, {"value": "stretch"}],
   "apply": {"via": "gamescope", "atom": "GAMESCOPE_NEW_SCALING_SCALER", "values": {"auto": 0, "fit": 2, "stretch": 4}}},
  {"id": "video.filter", "section": "Video", "label": "Filter", "default": "linear",
   "choices": [{"value": "linear"}, {"value": "nearest"}],
   "apply": {"via": "gamescope", "atom": "GAMESCOPE_NEW_SCALING_FILTER", "values": {"linear": 0, "nearest": 1}}}
]}
EOF
}

value_of() {
  jq -r --arg id "$1" '.[$id] | "\(.value) \(.layer)"' <<<"$output"
}

@test "with nothing remembered every row is its default" {
  gotg settings get gb env-gb-tetris --table "$table"
  [ "$status" -eq 0 ]
  [ "$(value_of video.scaler)" = "auto default" ]
  [ "$(value_of video.filter)" = "linear default" ]
}

@test "the game's choice beats the console's, and setting the console clears that game's own" {
  gotg settings set gb env-gb-tetris video.scaler=stretch video.filter=nearest
  [ "$status" -eq 0 ]
  gotg settings set gb env-gb-zelda video.scaler=stretch
  gotg settings set gb env-gb-zelda --console video.scaler=fit
  [ "$status" -eq 0 ]
  gotg settings get gb env-gb-tetris --table "$table"
  [ "$(value_of video.scaler)" = "stretch game" ]
  [ "$(value_of video.filter)" = "nearest game" ]
  gotg settings get gb env-gb-zelda --table "$table"
  [ "$(value_of video.scaler)" = "fit console" ]
  [ "$(value_of video.filter)" = "linear default" ]
}

@test "a Deck's handheld and docked choices are kept apart" {
  gotg settings set gb env-gb-tetris video.scaler=stretch
  GOTG_EXTERNAL_DISPLAY=1 run --separate-stderr "$GOTG_BIN" settings get gb env-gb-tetris --table "$table"
  [ "$(value_of video.scaler)" = "auto default" ]
  jq -e '.["deck-handheld"].game["gb/env-gb-tetris"]["video.scaler"] == "stretch"' "$GOTG_CONFIG_DIR/settings.json"
}

@test "a pair that is not id=value is refused and the file is left alone" {
  gotg settings set gb env-gb-tetris video.scaler=fit
  gotg settings set gb env-gb-tetris 'video.scaler=$(id)'
  [ "$status" -ne 0 ]
  gotg settings set gb env-gb-tetris
  [ "$status" -ne 0 ]
  jq -e '.["deck-handheld"].game["gb/env-gb-tetris"] == {"video.scaler": "fit"}' "$GOTG_CONFIG_DIR/settings.json"
}
