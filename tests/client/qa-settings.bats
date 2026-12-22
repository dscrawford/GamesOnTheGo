#!/usr/bin/env bats
# `gotg qa --settings`: the walk against a stand-in gotg-killswitch, and the
# grading against recordings synthesized so the right answer is known.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  load_client_libs
  unset GAMESCOPE_WAYLAND_DISPLAY
  export GOTG_ENV_STATE="$TEST_TMP/env-state"
  TABLE="$TEST_TMP/settings.json"
  cat >"$TABLE" <<'EOF'
{"retroarch": {"port": 55355},
 "rows": [
  {"id": "video.scaler", "section": "Video", "label": "Scaling", "default": "auto", "observe": "bbox",
   "choices": [{"value": "auto"}, {"value": "fit"}],
   "apply": {"via": "gamescope", "atom": "GAMESCOPE_NEW_SCALING_SCALER", "values": {"auto": 0, "fit": 2}},
   "read": {"via": "gamescope"}},
  {"id": "video.shader", "section": "Video", "label": "Shader", "default": "nearest", "observe": "colors",
   "choices": [{"value": "nearest"}, {"value": "bilinear"}],
   "apply": {"via": "retroarch", "commands": {"nearest": "SET_SHADER n", "bilinear": "SET_SHADER b"}}},
  {"id": "video.aspect", "section": "Video", "label": "Aspect", "default": "core",
   "choices": [{"value": "core"}, {"value": "full"}],
   "apply": {"via": "restart"}}
 ]}
EOF
  RUN="$TEST_TMP/run"
  mkdir -p "$RUN/settings"
}

# A gotg-killswitch whose --apply reads every choice back as taken.
fake_killswitch() {
  {
    printf '#!%s\n' "$(command -v bash)"
    cat <<'EOF'
[ "$1" = --apply ] || exit 2
printf '%s\n' "$*" >>"$FAKE_LOG"
pair="$3"
echo "$pair now=${pair#*=} raw=[1]"
EOF
  } >"$TEST_TMP/gotg-killswitch"
  chmod +x "$TEST_TMP/gotg-killswitch"
  export GOTG_KILLSWITCH_BIN="$TEST_TMP/gotg-killswitch" FAKE_LOG="$TEST_TMP/applied"
}

# A RetroArch command port on UDP $1; every command it got goes to $RA_LOG.
fake_retroarch() {
  export RA_LOG="$TEST_TMP/retroarch.log"
  python3 -c '
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind(("127.0.0.1", int(sys.argv[1])))
open(sys.argv[3], "w").close()
with open(sys.argv[2], "a", buffering=1) as log:
    while True:
        log.write(s.recv(4096).decode().strip() + "\n")
' "$1" "$RA_LOG" "$TEST_TMP/retroarch.ready" &
  RA_PID=$!
  wait_for 10 test -e "$TEST_TMP/retroarch.ready"
}

teardown() {
  [[ -z "${RA_PID:-}" ]] || kill "$RA_PID" 2>/dev/null || true
}

# Two seconds of one still frame, a box on red, then two of a moving test card: a shader
# whose choice lands at second 3 changed the colours; one at second 1 did not.
red_then_card() {
  ffmpeg -hide_banner -loglevel error -y \
    -f lavfi -i "color=red:size=320x240:rate=10:d=2,drawbox=x=40:y=40:w=100:h=100:color=blue:t=fill" \
    -f lavfi -i "testsrc2=size=320x240:rate=10:d=2" \
    -filter_complex "[0:v][1:v]concat=n=2:v=1[v]" -map "[v]" "$RUN/video.mkv"
}

@test "plan: a row is walked only where its backend is, and says why not" {
  run -0 qa_settings_plan "$TABLE"
  [ "$(jq -sr '.[0].why' <<<"$output")" = "no gamescope here" ]
  [ "$(jq -sr '.[1].why' <<<"$output")" = "" ]
  [ "$(jq -sr '.[2].why' <<<"$output")" = "restart: not live" ]
  [ "$(jq -sr '.[2].observe' <<<"$output")" = none ]
  GAMESCOPE_WAYLAND_DISPLAY=gamescope-0 run -0 qa_settings_plan "$TABLE"
  [ "$(jq -sr '.[0].why' <<<"$output")" = "" ]
}

@test "plan: RetroArch rows need the command port, Dolphin's a state directory" {
  jq 'del(.retroarch)' "$TABLE" >"$TEST_TMP/noport.json"
  run -0 qa_settings_plan "$TEST_TMP/noport.json"
  [ "$(jq -sr '.[1].why' <<<"$output")" = "no RetroArch command port" ]
  unset GOTG_ENV_STATE
  run -1 qa_settings_have "$TABLE" pipe
}

@test "plan: the budget is the walked rows' choices, a Dolphin ring the longest" {
  qa_settings_plan "$TABLE" >"$TEST_TMP/plan"
  [ "$(qa_settings_budget <"$TEST_TMP/plan")" = 10 ]
  jq -c '{id: "video.aspect", via: "pipe", why: "", choices: ["4:3", "16:9"],
          budget: 45}' -n >>"$TEST_TMP/plan"
  [ "$(qa_settings_budget <"$TEST_TMP/plan")" = 100 ]
}

@test "walk: each offered choice goes through --apply, in order, timed and placed in the recording" {
  fake_killswitch
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  date +%s.%N >"$RUN/recording.start"
  GOTG_QA_SETTINGS_SETTLE=0 run -0 qa_settings_walk "$RUN" "$TABLE" 0
  [ -f "$RUN/settings/done" ]
  [ "$(cat "$FAKE_LOG")" = "--apply $TABLE video.shader=nearest
--apply $TABLE video.shader=bilinear" ]
  [ "$(jq -sr 'map(select(.value)) | map(.said) | join("|")' "$RUN/settings/walk.jsonl")" = \
    "video.shader=nearest now=nearest raw=[1]|video.shader=bilinear now=bilinear raw=[1]" ]
  jq -se '.[0].before >= 0 and all(.[1:][]; .ms >= 0 and .pre <= .at and .status == 0)' "$RUN/settings/walk.jsonl"
}

@test "walk: a shader row is walked with RetroArch paused, a still frame noted, and resumed after" {
  fake_killswitch
  port=$((20000 + RANDOM % 20000))
  jq --argjson p "$port" '.retroarch.port = $p' "$TABLE" >"$TEST_TMP/t.json"
  fake_retroarch "$port"
  qa_settings_plan "$TEST_TMP/t.json" >"$RUN/settings/plan.jsonl"
  date +%s.%N >"$RUN/recording.start"
  GOTG_QA_SETTINGS_SETTLE=0 run -0 qa_settings_walk "$RUN" "$TEST_TMP/t.json" 0
  jq -se '.[0].still >= .[0].before and .[1].pre >= .[0].still' "$RUN/settings/walk.jsonl"
  [ "$(paste -sd, "$RA_LOG")" = "PAUSE_TOGGLE,PAUSE_TOGGLE" ]
}

@test "walk: a session that is over is not walked" {
  fake_killswitch
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  echo 124 >"$RUN/status"
  run -0 qa_settings_walk "$RUN" "$TABLE" 0
  [ ! -e "$FAKE_LOG" ]
  [ ! -e "$RUN/settings/done" ]
}

@test "read-back: the value --apply says is in effect, set, or why it failed" {
  [ "$(qa_settings_readback video.shader crt 'video.shader=crt now=crt raw=[2]' 0)" = crt ]
  [ "$(qa_settings_readback video.shader crt 'video.shader=crt now=set' 0)" = set ]
  [ "$(qa_settings_readback video.shader crt 'video.shader=crt failed: no answer' 1)" = "failed: no answer" ]
  [ "$(qa_settings_readback video.shader crt 'video.shader: crt is not built yet' 2)" = \
    "failed: video.shader: crt is not built yet (exit 2)" ]
}

@test "frame: bbox and detail must move when the choice did, and nothing is asked of none" {
  [[ "$(qa_settings_frame_check bbox 1 '940x720 300 90' '1280x720 300 90')" == "ok bbox 940x720 -> 1280x720" ]]
  [[ "$(qa_settings_frame_check bbox 1 '940x720 300 90' '940x720 900 140')" == "bad bbox unchanged 940x720" ]]
  [[ "$(qa_settings_frame_check bbox 0 '940x720 300 90' '940x720 300 90')" == "ok same choice, 940x720" ]]
  [[ "$(qa_settings_frame_check colors 1 '640x480 70000 150' '640x480 66000 58')" == "ok detail 150 -> 58" ]]
  [[ "$(qa_settings_frame_check colors 1 '640x480 70000 150' '640x480 110000 228')" == "ok detail 150 -> 228" ]]
  [[ "$(qa_settings_frame_check colors 1 '640x480 70000 150' '640x480 99000 160')" == "bad detail unchanged 150 -> 160" ]]
  [[ "$(qa_settings_frame_check none 1 '640x480 211 5' '640x480 215 5')" == "ok drawn, no change expected" ]]
  [[ "$(qa_settings_frame_check none 1 '' '640x480 1 0')" == "bad blank frame" ]]
  [[ "$(qa_settings_frame_check colors 1 '640x480 211 5' '')" == "bad no frame" ]]
}

@test "grade: a read-back that matches and a frame that moved pass; the rest are graded for what they are" {
  red_then_card
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": 1.0}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=nearest raw=[0]", "status": 0, "ms": 120, "at": 1.0}
{"id": "video.shader", "value": "bilinear", "said": "video.shader=bilinear now=bilinear raw=[1]", "status": 0, "ms": 340, "pre": 1.9, "at": 3.0}
EOF
  qa_settings_grade "$RUN"
  r="$RUN/settings/results.jsonl"
  [ "$(jq -sr 'map("\(.row) \(.choice) \(.grade)") | join(",")' "$r")" = \
    "video.scaler - skip,video.shader nearest pass,video.shader bilinear pass,video.aspect - skip" ]
  [[ "$(jq -sr '.[2].frame' "$r")" == *" px changed" ]]
  [ -f "$RUN/settings/frames/video.shader=bilinear.png" ]
}

@test "grade: a frame grabber that reads stdin does not eat the choices still to grade" {
  red_then_card
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": 1.0}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=nearest raw=[0]", "status": 0, "ms": 1, "at": 1.0}
{"id": "video.shader", "value": "bilinear", "said": "video.shader=bilinear now=bilinear raw=[1]", "status": 0, "ms": 1, "at": 3.0}
EOF
  # As ffmpeg does, given the chance: a real run lost "bi" of "bilinear" so.
  eval "real_$(declare -f qa_frame)"
  qa_frame() { cat >/dev/null; real_qa_frame "$@"; }
  qa_settings_grade "$RUN"
  [ "$(jq -sr 'map(select(.row == "video.shader") | .choice) | join(",")' "$RUN/settings/results.jsonl")" = \
    "nearest,bilinear" ]
}

@test "grade: a colour change that never shows fails though the read-back says it took" {
  ffmpeg -hide_banner -loglevel error -y -f lavfi -i "color=red:size=320x240:rate=10:d=4,drawbox=x=40:y=40:w=100:h=100:color=blue:t=fill" "$RUN/video.mkv"
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": 1.0}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=nearest raw=[0]", "status": 0, "ms": 1, "at": 1.0}
{"id": "video.shader", "value": "bilinear", "said": "video.shader=bilinear now=bilinear raw=[1]", "status": 0, "ms": 1, "pre": 1.9, "at": 3.0}
EOF
  qa_settings_grade "$RUN"
  [ "$(jq -sr '.[2].grade + ": " + .[2].frame' "$RUN/settings/results.jsonl")" = "fail: picture unchanged (0 px)" ]
}

@test "grade: a shader row on a picture that moved while paused is skipped, saying why" {
  red_then_card
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": 3.0}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=nearest raw=[0]", "status": 0, "ms": 1, "at": 1.0}
{"id": "video.shader", "value": "bilinear", "said": "video.shader=bilinear now=bilinear raw=[1]", "status": 0, "ms": 1, "at": 3.0}
EOF
  qa_settings_grade "$RUN"
  r="$RUN/settings/results.jsonl"
  [[ "$(jq -sr '.[2].grade + ": " + .[2].why' "$r")" == \
    "skip: not verifiable by frames: the picture moved while paused ("*" px)" ]]
  qa_settings_table "$r" | grep "bilinear .* skip .*not verifiable by frames" >/dev/null
}

@test "grade: a shader row walked without a pause is skipped, not graded on a moving picture" {
  red_then_card
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": null}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=nearest raw=[0]", "status": 0, "ms": 1, "at": 1.0}
{"id": "video.shader", "value": "bilinear", "said": "video.shader=bilinear now=bilinear raw=[1]", "status": 0, "ms": 1, "at": 3.0}
EOF
  qa_settings_grade "$RUN"
  [ "$(jq -sr 'map(select(.row == "video.shader") | .grade + " " + .why) | unique | join("|")' \
    "$RUN/settings/results.jsonl")" = "skip not verifiable by frames: the game was not paused" ]
}

@test "grade: set-only where nothing reads back, fail on a wrong read-back or a choice never reached" {
  red_then_card
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": 1.0}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=set", "status": 0, "ms": 1, "at": 1.0}
EOF
  qa_settings_grade "$RUN"
  r="$RUN/settings/results.jsonl"
  [ "$(jq -sr '.[1].grade' "$r")" = set-only ]
  [ "$(jq -sr '.[2].grade + ": " + .[2].why' "$r")" = "fail: not reached before the run ended" ]
  sed -i 's/now=set/now=bilinear raw=[1]/' "$RUN/settings/walk.jsonl"
  qa_settings_grade "$RUN"
  [ "$(jq -sr '.[1].grade + " " + .[1].readback' "$r")" = "fail bilinear" ]
}

@test "grade: a row that reads back and said nothing fails, rather than passing as set-only" {
  red_then_card
  jq '.rows[1].read = {"via": "log", "file": "{state}/ra.log", "after": "Applying shader:",
        "values": {"nearest": "/n", "bilinear": "/b"}}' "$TABLE" >"$TEST_TMP/t.json"
  qa_settings_plan "$TEST_TMP/t.json" >"$RUN/settings/plan.jsonl"
  cat >"$RUN/settings/walk.jsonl" <<'EOF'
{"id": "video.shader", "before": 0.5, "still": 1.0}
{"id": "video.shader", "value": "nearest", "said": "video.shader=nearest now=set", "status": 0, "ms": 1750, "at": 1.0}
EOF
  qa_settings_grade "$RUN"
  [ "$(jq -sr '.[1].grade + " " + .[1].readback' "$RUN/settings/results.jsonl")" = "fail none" ]
}

@test "verdict: the settings axis is there only for a --settings run, and fails on any fail" {
  red_then_card
  qa_settings_plan "$TABLE" >"$RUN/settings/plan.jsonl"
  : >"$RUN/settings/walk.jsonl"
  run -0 qa_settings_verdict "$RUN"
  [ "$(jq -c '{pass, fail, skip}' <<<"$output")" = '{"pass":false,"fail":2,"skip":2}' ]
  jq '.rows |= map(select(.id != "video.shader"))' "$TABLE" >"$TEST_TMP/t.json"
  qa_settings_plan "$TEST_TMP/t.json" >"$RUN/settings/plan.jsonl"
  run -0 qa_settings_verdict "$RUN"
  [ "$(jq -c '{pass, why}' <<<"$output")" = '{"pass":null,"why":"no row is offered here"}' ]
}

@test "table: row, choice, apply time, read-back, grade and frame check, one line each" {
  printf '%s\n' \
    '{"row":"video.shader","choice":"bilinear","ms":340,"readback":"bilinear","frame":"detail 1 -> 9","grade":"pass"}' \
    '{"row":"video.scaler","choice":"-","ms":null,"readback":"-","frame":"-","grade":"skip","why":"no gamescope here"}' \
    >"$TEST_TMP/results"
  run -0 qa_settings_table "$TEST_TMP/results"
  [[ "${lines[0]}" == *"row"*"choice"*"apply"*"read-back"*"grade"*"frame"* ]]
  [[ "${lines[1]}" =~ video\.shader\ +bilinear\ +0\.3s\ +bilinear\ +pass\ +detail\ 1\ -\>\ 9 ]]
  [[ "${lines[2]}" =~ video\.scaler\ +-\ +-\ +-\ +skip\ +no\ gamescope\ here ]]
}

@test "args: --settings is asked for, written down, run again and sent to a real machine" {
  _qa_parse_args usa.zelda --settings
  [ "$QA_SETTINGS" = 1 ]
  QA_VARIANT="" QA_DURATION=60 QA_BOOT_WAIT=15 QA_BLESS="" QA_OVERLAY_AT=""
  [ "$(_qa_remote_args | tr '\n' ' ')" = "usa.zelda --duration 60 --boot-wait 15 --settings " ]
  qa_record_run "$TEST_TMP/r" usa.zelda "" desktop 60 15 "" "" "" none 1
  [ "$(jq .settings "$TEST_TMP/r/run.json")" = true ]
  [[ "$(qa_rerun_args "$TEST_TMP/r")" == *" --settings" ]]
  qa_record_run "$TEST_TMP/s" usa.zelda "" desktop 60 15 ""
  [[ "$(qa_rerun_args "$TEST_TMP/s")" != *"--settings"* ]]
  _qa_parse_args usa.zelda
  [ -z "$QA_SETTINGS" ]
}

@test "prepare: the launch's table is planned and the run made long enough to walk it" {
  fake_killswitch
  settings_overlay() { printf '%s\n%s\n' "$TABLE" "desktop-docked snes env-snes"; }
  PLAY_ATTR=env-snes QA_PLATFORM=snes QA_BOOT_WAIT=30 QA_DURATION=20
  qa_record_run "$RUN" usa.zelda "" desktop 20 30 ""
  _qa_settings_prepare "$RUN"
  [ "$QA_SETTINGS_TABLE" = "$TABLE" ]
  [ "$QA_DURATION" = 45 ]
  [ "$(jq .duration "$RUN/run.json")" = 45 ]
  [ "$(wc -l <"$RUN/settings/plan.jsonl")" = 3 ]
}

@test "prepare: a game with no table, or no gotg-killswitch, is refused" {
  fake_killswitch
  settings_overlay() { :; }
  PLAY_ATTR=env-x QA_PLATFORM=x
  run _qa_settings_prepare "$RUN"
  [[ "$output" == *"env-x has no settings table"* ]]
  export GOTG_KILLSWITCH_BIN="" PATH="$TEST_TMP/empty"
  run _qa_settings_prepare "$RUN"
  [[ "$output" == *"--settings needs gotg-killswitch"* ]]
}

@test "qa --help names --settings" {
  run -0 _qa_parse_args --help
  [[ "$output" == *"--settings"*"gotg-killswitch --apply"* ]]
}

@test "cleanup: a walk that already finished does not fail the run on its way out" {
  sleep 0 &
  QA_WALK_PID=$!
  wait "$QA_WALK_PID"
  QA_PAD_PID="" QA_ROUTER_PID="" QA_SINK_MODULE="" QA_PULSE_PID=""
  run -0 bash -c "set -e; $(declare -f qa_cleanup); QA_WALK_PID=$QA_WALK_PID; qa_cleanup; echo reached"
  [ "$output" = reached ]
}

@test "walk: hotkeys are pressed on cage's Xwayland, and nothing else is sent there" {
  fake_killswitch
  printf '#!%s\necho "DISPLAY=${DISPLAY:-none} $3" >>"$FAKE_LOG"\necho "$3 now=set"\n' "$(command -v bash)" \
    >"$TEST_TMP/gotg-killswitch"
  jq '.rows += [{"id": "video.swap", "section": "Video", "label": "Swap", "default": "off",
        "choices": [{"value": "off"}, {"value": "on"}],
        "apply": {"via": "keys", "class": "melonDS", "chord": ["Prior"], "order": ["off", "on"]}}]' \
    "$TABLE" >"$TEST_TMP/t.json"
  qa_settings_plan "$TEST_TMP/t.json" >"$RUN/settings/plan.jsonl"
  [ "$(jq -sr '.[3].why' "$RUN/settings/plan.jsonl")" = "" ]
  date +%s.%N >"$RUN/recording.start"
  echo :7 >"$RUN/display"
  DISPLAY=:0 GOTG_QA_SETTINGS_SETTLE=0 run -0 qa_settings_walk "$RUN" "$TEST_TMP/t.json" 0
  [ "$(cat "$FAKE_LOG")" = "DISPLAY=:0 video.shader=nearest
DISPLAY=:0 video.shader=bilinear
DISPLAY=:7 video.swap=off
DISPLAY=:7 video.swap=on" ]
}
