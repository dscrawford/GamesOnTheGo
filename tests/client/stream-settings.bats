#!/usr/bin/env bats
# The overlay's Stream section, the client's half: presets, the choice kept per
# display, and what Moonlight's log says the stream is.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  load_client_libs
  unset GOTG_STREAM_RESOLUTION GOTG_STREAM_MAX_HEIGHT
  export GOTG_SYS="$TEST_TMP/sys"
  mkdir -p "$GOTG_SYS/class/drm"
}

@test "presets scale the display down, its shape kept, and never up" {
  [ "$(stream_preset_mode low 1280x800)" = 1152x720 ]
  [ "$(stream_preset_mode balanced 1280x800)" = 1280x800 ]
  [ "$(stream_preset_mode sharp 1280x800)" = 1280x800 ]
  [ "$(stream_preset_mode low 3840x2160)" = 1280x720 ]
  [ "$(stream_preset_mode balanced 3840x2160)" = 1920x1080 ]
  [ "$(stream_preset_mode sharp 3840x2160)" = 2560x1440 ]
  [ "$(stream_preset_mode sharp 3440x1440)" = 3440x1440 ]
}

@test "auto is what the stream would have asked for anyway" {
  GOTG_STREAM_RESOLUTION=1600x900
  [ "$(stream_preset_mode auto 3840x2160)" = 1600x900 ]
}

@test "each preset has its bitrate; auto leaves it to Moonlight" {
  [ "$(stream_preset_bitrate low)" = 10000 ]
  [ "$(stream_preset_bitrate balanced)" = 20000 ]
  [ "$(stream_preset_bitrate sharp)" = 40000 ]
  [ -z "$(stream_preset_bitrate auto)" ]
}

@test "a choice is kept per display, and nothing or nonsense kept is auto" {
  [ "$(stream_settings_load docked)" = "auto 0 0" ]
  stream_settings_save docked sharp 120 0
  stream_settings_save handheld low 0 5000
  [ "$(stream_settings_load docked)" = "sharp 120 0" ]
  [ "$(stream_settings_load handheld)" = "low 0 5000" ]
  echo '{"docked": {"preset": "rm -rf", "fps": 60}}' >"$(stream_settings_file)"
  [ "$(stream_settings_load docked)" = "auto 0 0" ]
  echo 'not json' >"$(stream_settings_file)"
  [ "$(stream_settings_load docked)" = "auto 0 0" ]
  stream_settings_save docked balanced 60 0
  [ "$(stream_settings_load docked)" = "balanced 60 0" ]
}

@test "Moonlight's log becomes what the overlay shows, from the line the stream started at" {
  mkdir -p "$GOTG_STATE_DIR"
  cat >"$(stream_client_log)" <<'LOG'
00:00:01 - SDL Info (0): Video stream is 3840x2160x60 (format 0x1)
LOG
  cat >>"$(stream_client_log)" <<'LOG'
00:00:01 - SDL Info (0): Video bitrate: 20000 kbps
00:00:02 - SDL Info (0): Video stream is 1920x1080x60 (format 0x100)
00:00:04 - SDL Info (0): net latency: 12 ms | packet loss: 0.50% | fps: 59.9
00:00:05 - SDL Info (0): IDR frame request sent
00:00:06 - SDL Info (0): net latency: 14 ms | packet loss: 1.25% | fps: 59.0
LOG
  [ "$(stream_stats_from_log 1 | jq -c .)" = \
    '{"resolution":"1920x1080","fps":60,"bitrate":20000,"codec":"HEVC","latency_ms":14,"loss_pct":1.25,"idr_requests":1}' ]
  [ "$(stream_stats_from_log 0 | jq -r .codec)" = HEVC ]
  [ "$(stream_stats_from_log 6 | jq -c '[.resolution, .latency_ms]')" = '["",null]' ]
  echo '00:00:09 - SDL Info (0): Video stream is 1280x720x30 (format 0x1000)' >>"$(stream_client_log)"
  [ "$(stream_stats_from_log 6 | jq -r .codec)" = AV1 ]
}

@test "the overlay's pick is taken once, and only when it is one" {
  mkdir -p "$(stream_live_dir)"
  echo '{"preset": "low", "fps": 30, "bitrate": 0}' >"$(stream_live_dir)/apply.json"
  [ "$(stream_live_take_apply)" = "low 30 0 true" ]
  echo '{"preset": "balanced", "fps": 0, "bitrate": 0, "save": false}' >"$(stream_live_dir)/apply.json"
  [ "$(stream_live_take_apply)" = "balanced 0 0 false" ]
  ! stream_live_take_apply
  echo '{"preset": "$(reboot)", "fps": 30}' >"$(stream_live_dir)/apply.json"
  ! stream_live_take_apply
  [ ! -e "$(stream_live_dir)/apply.json" ]
}

@test "stream.json names each preset's mode here and the size the host started at" {
  stream_live_state desk docked 3840x2160 balanced 1920x1080 60 20000 1920x1080 0 "90 0"
  local f
  f="$(stream_live_dir)/stream.json"
  [ "$(jq -r .pid "$f")" = "$$" ]
  [ "$(jq -c '[.display, .preset, .resolution, .fps, .bitrate, .launched, .reconnecting]' "$f")" = \
    '["docked","balanced","1920x1080",60,20000,"1920x1080",false]' ]
  [ "$(jq -c '[.pick_fps, .pick_bitrate]' "$f")" = '[90,0]' ]
  [ "$(jq -c '[.presets.low, .presets.sharp]' "$f")" = \
    '[{"resolution":"1280x720","bitrate":10000},{"resolution":"2560x1440","bitrate":40000}]' ]
  [ "$(stat -c %a "$(stream_live_dir)")" = 700 ]
}
