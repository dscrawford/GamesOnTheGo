#!/usr/bin/env bats
# The resolution `gotg stream play` asks Moonlight for, from the connected displays.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  load_client_libs
  unset GOTG_STREAM_RESOLUTION
  export GOTG_SYS="$TEST_TMP/sys"
  mkdir -p "$GOTG_SYS/class/drm"
}

display() {
  local dir="$GOTG_SYS/class/drm/card0-$1"
  mkdir -p "$dir"
  printf '%s\n' "$2" >"$dir/status"
  printf '%s\n' "$3" >"$dir/modes"
}

@test "a portrait built-in panel streams landscape" {
  display eDP-1 connected 800x1280
  [ "$(stream_screen)" = 1280x800 ]
}

@test "a landscape built-in panel is taken as it is" {
  display eDP-1 connected 1920x1080
  [ "$(stream_screen)" = 1920x1080 ]
}

@test "an external display wins over the panel" {
  display eDP-1 connected 800x1280
  display HDMI-A-1 connected 1920x1080
  [ "$(stream_screen)" = 1920x1080 ]
}

@test "a 4K television streams at 1080p, the client scales it up" {
  display eDP-1 connected 800x1280
  display DP-3 connected 3840x2160
  [ "$(stream_screen)" = 1920x1080 ]
}

@test "the cap keeps a wide display's shape" {
  display DP-1 connected 3440x1440
  [ "$(stream_screen)" = 2580x1080 ]
}

@test "GOTG_STREAM_MAX_HEIGHT raises the cap" {
  display DP-3 connected 3840x2160
  GOTG_STREAM_MAX_HEIGHT=2160
  [ "$(stream_screen)" = 3840x2160 ]
}

@test "GOTG_STREAM_RESOLUTION overrides the displays" {
  display eDP-1 connected 800x1280
  GOTG_STREAM_RESOLUTION=1024x640 run stream_screen
  [ "$output" = 1024x640 ]
}
