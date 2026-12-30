#!/usr/bin/env bats
# The QA analyzers, against synthesized media whose defects are chosen: a sine
# wave, silence, a two-second gap; motion, black, a frozen frame. What ffmpeg
# reports about real captures is asserted here against inputs where the right
# answer is known by construction.

bats_require_minimum_version 1.5.0

load helper

setup_file() {
  export QA_FIX="$BATS_FILE_TMPDIR/fix"
  mkdir -p "$QA_FIX"
  local ff="ffmpeg -hide_banner -loglevel error -y"
  $ff -f lavfi -i sine=frequency=440:duration=6 -ar 48000 "$QA_FIX/sine.wav"
  $ff -f lavfi -i anullsrc=r=48000:cl=stereo:d=6 "$QA_FIX/silent.wav"
  $ff -f lavfi -i sine=frequency=440:duration=6 -ar 48000 \
    -af "volume=enable='between(t,2,4)':volume=0" "$QA_FIX/gap.wav"
  $ff -f lavfi -i testsrc2=duration=6:size=320x240:rate=30 "$QA_FIX/moving.mkv"
  $ff -f lavfi -i color=black:duration=6:size=320x240:rate=30 "$QA_FIX/black.mkv"
  $ff -f lavfi -i color=red:duration=6:size=320x240:rate=30 "$QA_FIX/still.mkv"
  # As wf-recorder writes a screen that never changes: its first and last frames.
  $ff -f lavfi -i color=black:duration=6:size=320x240:rate=30 \
    -vf "select='eq(n\\,0)+eq(n\\,179)'" -fps_mode vfr "$QA_FIX/sparse.mkv"
}

setup() {
  setup_env
  load_client_libs
}

# --- audio ---

@test "audio: a sine wave has signal and no silence" {
  run -0 qa_audio_stats "$QA_FIX/sine.wav"
  [ "$(jq '.rms_db > -45' <<<"$output")" = "true" ]
  [ "$(jq '.longest_silence < 0.5' <<<"$output")" = "true" ]
}

@test "audio: silence is reported as silence, not as an error" {
  run -0 qa_audio_stats "$QA_FIX/silent.wav"
  [ "$(jq '.rms_db <= -90' <<<"$output")" = "true" ]
  [ "$(jq '.longest_silence > 5' <<<"$output")" = "true" ]
}

@test "audio: a two-second dropout is found and measured" {
  run -0 qa_audio_stats "$QA_FIX/gap.wav"
  [ "$(jq '.longest_silence > 1.5 and .longest_silence < 2.5' <<<"$output")" = "true" ]
}

# --- video ---

@test "video: motion is neither black nor frozen" {
  run -0 qa_video_stats "$QA_FIX/moving.mkv" 1
  [ "$(jq '.black_total < 0.5' <<<"$output")" = "true" ]
  [ "$(jq '.freeze_in_window < 0.5' <<<"$output")" = "true" ]
}

@test "video: a black clip is black, and also frozen" {
  run -0 qa_video_stats "$QA_FIX/black.mkv" 1
  [ "$(jq '.black_total > 4' <<<"$output")" = "true" ]
}

@test "video: a capture with no frames in the window is black and frozen there" {
  run -0 qa_video_stats "$QA_FIX/sparse.mkv" 1
  [ "$(jq '.black_in_window > 4' <<<"$output")" = "true" ]
  [ "$(jq '.freeze_in_window > 4' <<<"$output")" = "true" ]
}

@test "video: a still frame freezes without being black" {
  run -0 qa_video_stats "$QA_FIX/still.mkv" 1
  [ "$(jq '.black_total < 0.5' <<<"$output")" = "true" ]
  [ "$(jq '.freeze_in_window > 2' <<<"$output")" = "true" ]
}

# --- golden frames ---

@test "golden: a frame matches itself" {
  qa_frame "$QA_FIX/still.mkv" 2 "$TEST_TMP/a.png"
  run -0 qa_phash "$TEST_TMP/a.png" "$TEST_TMP/a.png"
  [ "$(jq -n "$output < 1" 2>/dev/null)" = "true" ]
}

@test "golden: different scenes are far apart" {
  qa_frame "$QA_FIX/still.mkv" 2 "$TEST_TMP/a.png"
  qa_frame "$QA_FIX/moving.mkv" 2 "$TEST_TMP/b.png"
  distance="$(qa_phash "$TEST_TMP/a.png" "$TEST_TMP/b.png")"
  [ "$(jq -n "$distance > 5")" = "true" ]
}

# --- verdict ---

# A run directory as a session leaves it: captures plus the emulator's exit.
make_rundir() {
  local dir="$1" wav="$2" video="$3" status="${4:-0}"
  mkdir -p "$dir"
  cp "$wav" "$dir/audio.wav"
  cp "$video" "$dir/video.mkv"
  printf '%s\n' "$status" >"$dir/status"
}

@test "verdict: good captures pass every axis" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .pass "$TEST_TMP/run/verdict.json")" = "true" ]
  [ "$(jq .checks.graphics.pass "$TEST_TMP/run/verdict.json")" = "null" ]
}

@test "verdict: silence fails audio and only audio" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/silent.wav" "$QA_FIX/moving.mkv"
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .pass "$TEST_TMP/run/verdict.json")" = "false" ]
  [ "$(jq .checks.audio.pass "$TEST_TMP/run/verdict.json")" = "false" ]
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = "true" ]
}

@test "verdict: a frozen screen fails the controller axis" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/still.mkv"
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = "false" ]
}

@test "verdict: an emulator that died early fails boots" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv" 127
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.boots.pass "$TEST_TMP/run/verdict.json")" = "false" ]
}

@test "verdict: a matching golden passes graphics" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  qa_frame "$QA_FIX/moving.mkv" 4 "$TEST_TMP/run/golden.png"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.graphics.pass "$TEST_TMP/run/verdict.json")" = "true" ]
}

@test "verdict: a wrong golden fails graphics" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  qa_frame "$QA_FIX/still.mkv" 4 "$TEST_TMP/run/golden.png"
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.graphics.pass "$TEST_TMP/run/verdict.json")" = "false" ]
}

@test "verdict: a capture much shorter than the run fails video and controller" {
  # A screen that stops changing stops producing frames — a 6s capture of a
  # 45s run is a stuck emulator, however healthy each captured frame looks.
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  run -1 qa_verdict "$TEST_TMP/run" 1 45
  [ "$(jq .checks.video.pass "$TEST_TMP/run/verdict.json")" = "false" ]
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = "false" ]
}

# --- RetroArch: what it actually ran with ---

# A RetroArch game's state as the launcher leaves it: gotg.cfg with two pads
# seated, and the log RetroArch wrote, its lines as RetroArch 1.22 prints them.
make_retroarch_run() {
  local run="$1" ra="$1/env-state/env-n64/config/retroarch"
  make_rundir "$run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  mkdir -p "$ra"
  cat >"$ra/gotg.cfg" <<'CFG'
video_driver = "vulkan"
input_joypad_driver = "sdl2"
input_player1_reserved_device = "danstick Player 1"
input_player1_device_reservation_type = "2"
input_player2_reserved_device = "danstick Player 2"
input_player2_device_reservation_type = "2"
input_player3_reserved_device = ""
input_player3_device_reservation_type = "0"
CFG
  cat >"$ra/retroarch.log" <<'LOG'
[INFO] [Config] Loading config: "/s/config/retroarch/retroarch.cfg".
[INFO] [Config] Appending config: "/s/config/retroarch/gotg.cfg".
[INFO] [Video] Using HW render, vulkan driver forced.
[INFO] [Input] Found joypad driver: "sdl2".
[INFO] [Autoconf] danstick Player 1 configured in port 1.
[INFO] [Autoconf] danstick Player 2 configured in port 2.
LOG
}

@test "retroarch: a run on gotg.cfg, its drivers and its seats passes" {
  make_retroarch_run "$TEST_TMP/run"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.retroarch.pass "$TEST_TMP/run/verdict.json")" = "true" ]
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = "true" ]
}

@test "retroarch: a first launch on RetroArch's defaults fails, and fails the controller" {
  # The Deck, 4403e4d: no retroarch.cfg yet, so --appendconfig was skipped.
  make_retroarch_run "$TEST_TMP/run"
  cat >"$TEST_TMP/run/env-state/env-n64/config/retroarch/retroarch.log" <<'LOG'
[ERROR] [Config] Config not found at: "/s/config/retroarch/retroarch.cfg".
[INFO] [Video] "glcore" saved as cached driver.
[INFO] [Input] Found joypad driver: "udev".
[INFO] [Autoconf] Xbox 360 Controller configured in port 1.
LOG
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  local v="$TEST_TMP/run/verdict.json"
  [ "$(jq .checks.retroarch.pass "$v")" = "false" ]
  [ "$(jq .checks.controller.pass "$v")" = "false" ]
  jq -r .checks.retroarch.why "$v" | grep 'gotg.cfg was not appended' >/dev/null
  jq -r .checks.retroarch.why "$v" | grep 'joypad driver udev, gotg.cfg says sdl2' >/dev/null
  jq -r .checks.retroarch.why "$v" | grep 'video driver glcore, gotg.cfg says vulkan' >/dev/null
  jq -r .checks.retroarch.why "$v" | grep 'not configured: danstick Player 2 in port 2' >/dev/null
}

@test "retroarch: a seated pad RetroArch put in another port fails the controller" {
  make_retroarch_run "$TEST_TMP/run"
  sed -i 's/Player 2 configured in port 2/Player 2 configured in port 3/' \
    "$TEST_TMP/run/env-state/env-n64/config/retroarch/retroarch.log"
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = "false" ]
}

@test "retroarch: a RetroArch game that wrote no log fails" {
  make_retroarch_run "$TEST_TMP/run"
  rm "$TEST_TMP/run/env-state/env-n64/config/retroarch/retroarch.log"
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.retroarch.pass "$TEST_TMP/run/verdict.json")" = "false" ]
}

@test "retroarch: a native port with the platform's gotg.cfg has no RetroArch opinion" {
  # Mario Kart 64 on SpaghettiKart: "RetroArch wrote no log" failed the pad too.
  make_retroarch_run "$TEST_TMP/run"
  rm "$TEST_TMP/run/env-state/env-n64/config/retroarch/retroarch.log"
  touch "$TEST_TMP/run/native-port"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.retroarch.pass "$TEST_TMP/run/verdict.json")" = "null" ]
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = "true" ]
}

@test "retroarch: a game on another emulator has no RetroArch opinion" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.retroarch.pass "$TEST_TMP/run/verdict.json")" = "null" ]
}

# --- process ancestry, which decides whose audio is the run's ---

# The name in /proc/<pid>/stat is the process's own to choose and may hold
# spaces, so ppid is not a field number. Reading it as one returned the tail of
# the name instead — measured: `npm exec open-w` answered "open-w)" — the walk
# failed, the emulator's audio was never moved onto the QA sink, and the run
# graded silent. A copy of the shell under such a name reproduces it.
@test "ancestry: a child whose name contains a space is still found" {
  # The shell's own binary, not coreutils: coreutils is a multi-call binary
  # that dispatches on argv[0] and refuses to run under any other name. The
  # trailing `:` keeps bash from exec'ing straight into sleep, which would
  # replace the name being tested.
  cp "$(readlink -f "/proc/$BASHPID/exe")" "$TEST_TMP/a b"
  chmod +x "$TEST_TMP/a b"
  "$TEST_TMP/a b" -c 'sleep 20; :' &
  local child=$! parent=$BASHPID
  wait_for 5 grep -qx 'a b' "/proc/$child/comm"
  run qa_pid_under "$child" "$parent"
  kill "$child" 2>/dev/null || true
  [ "$status" -eq 0 ]
}

@test "ancestry: a process is under its own parent, and not under a stranger" {
  run qa_pid_under "$$" "$PPID"
  [ "$status" -eq 0 ]
  run qa_pid_under "$$" 99999999
  [ "$status" -ne 0 ]
}

# A name can be chosen to look like a pid, so anything non-numeric ends the
# walk rather than being followed.
@test "ancestry: a non-numeric pid is refused" {
  run qa_pid_under "a b 1" 1
  [ "$status" -ne 0 ]
}

# --- the command ---

@test "qa: no id is an error with a usage line" {
  gotg qa
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"usage: gotg qa"* ]]
}

@test "qa: answers --help" {
  gotg qa --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"usage: gotg qa"* ]]
}

# --- the catalog ---

@test "a game imported since the cache was written is found after one refresh" {
  start_saves_service
  write_api_config
  add_game n64 "usa.old.z64" "rom" "Old"
  gotg refresh
  add_game n64 "usa.new.z64" "rom" "New"

  # The lookup is the first thing qa does; past it the run wants a pad
  # device and a compositor this test has no business starting, so the
  # messages are what is checked.
  gotg qa usa.new --duration 1
  [[ "$stderr" != *"no game called 'usa.new'"* ]]
  [[ "$stderr" == *"catalog updated"* ]]
  gotg qa usa.nowhere --duration 1
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no game called 'usa.nowhere'"* ]]
  stop_saves_service
}

# --- a run is its own machine ---

@test "a run reads no danstick the machine published before it" {
  export XDG_RUNTIME_DIR="$TEST_TMP/xdg"
  mkdir -p "$XDG_RUNTIME_DIR/danstick"
  echo "export SDL_GAMECONTROLLERCONFIG='030000005e0400008e02000010010000,danstick Player 1,a:b0'" \
    >"$XDG_RUNTIME_DIR/danstick/env.sh"
  danstick_published >/dev/null

  qa_scratch_env "$TEST_TMP/run"
  [ "$GOTG_ENV_STATE_DIR" = "$TEST_TMP/run/env-state" ]
  run danstick_published
  [ "$status" -ne 0 ]
}

# --- one directory per run ---

@test "two runs started in the same second get directories of their own" {
  local a b
  a="$(qa_new_rundir)"
  b="$(qa_new_rundir)"
  [ -d "$a" ] && [ -d "$b" ]
  [ "$a" != "$b" ]
  [[ "$a" == "$GOTG_STATE_DIR/qa/runs/"[0-9]*-* ]]
}


# --- machines: one box pretending to be several ------------------------------
#
# Every launch that worked here and failed on the Deck failed on a condition
# that could have been reproduced here: no host GL, X11 only, a C locale. A
# profile is those conditions, applied to the game alone.

@test "a machine profile is the exports and unsets the session applies" {
  run qa_machine_env deck
  [ "$status" -eq 0 ]
  [[ "$output" == *"unset WAYLAND_DISPLAY"* ]]
  [[ "$output" == *"export GOTG_FOREIGN_GL='1'"* ]]
  [[ "$output" == *"export LANG='C'"* ]]
  # And the session can source what it is given, and end up in that machine.
  local out
  out="$(env WAYLAND_DISPLAY=wayland-9 bash -c "$(qa_machine_env deck); printf '%s|%s|%s' \"\${WAYLAND_DISPLAY:-gone}\" \"\$GOTG_FOREIGN_GL\" \"\$LANG\"")"
  [ "$out" = "gone|1|C" ]
}

@test "the desktop is the machine this is, and changes nothing" {
  run qa_machine_env desktop
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "a machine nobody has described is refused, naming the ones that are" {
  run --separate-stderr qa_machine_env steamos-4
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no such machine profile: steamos-4"* ]]
  [[ "$stderr" == *"deck"* ]]
  [[ "$stderr" == *"desktop"* ]]
  # The table's own note is not a machine.
  run qa_machine_env _
  [ "$status" -ne 0 ]
}

@test "every profile exports only strings and unsets only names" {
  # A value with a space is one export; a name with a space is not a name.
  jq -e '
    to_entries | map(select(.key != "_")) | all(
      (.value.env // {} | to_entries | all(.value | type == "string")) and
      (.value.unset // [] | all(test("^[A-Z_][A-Z0-9_]*$")))
    )' "$GOTG_DATA/qa-machines.json"
}

@test "qa refuses a bad --machine before it downloads anything" {
  gotg qa usa.nothing --machine moon
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no such machine profile: moon"* ]]
}

@test "the tools use nixpkgs' mesa only where the host has none" {
  # The game follows the machine profile through its own launcher; cage,
  # its Xwayland and the recorder follow the host. A profile cannot conjure
  # a GPU: on an NVIDIA desktop nixpkgs' mesa drives nothing, and a
  # compositor handed it recorded twenty seconds of one frame.
  GOTG_HOST_GL="$TEST_TMP/no-such-driver" run qa_host_lacks_gl
  [ "$status" -eq 0 ]
  mkdir -p "$TEST_TMP/opengl-driver"
  GOTG_HOST_GL="$TEST_TMP/opengl-driver" run qa_host_lacks_gl
  [ "$status" -ne 0 ]
}

@test "a machine's shims stand in for a tool, first on the game's PATH" {
  # The Deck's xrandr describes a portrait panel shown rotated; a frame sized
  # from its starred mode came up on its side, and only a Deck says that.
  run qa_machine_env deck "$TEST_TMP/machine-bin"
  [ "$status" -eq 0 ]
  [ -x "$TEST_TMP/machine-bin/xrandr" ]
  [[ "$output" == *"export PATH="*"machine-bin"* ]]
  local seen
  seen="$(bash -c "$(qa_machine_env deck "$TEST_TMP/machine-bin"); xrandr --current | head -2")"
  [[ "$seen" == *"current 1280 x 800"* ]]
  [[ "$seen" == *"eDP-1 connected primary 1280x800+0+0 right"* ]]
}

@test "asked for no directory, a profile installs no shims and says nothing about PATH" {
  run qa_machine_env deck
  [ "$status" -eq 0 ]
  [[ "$output" != *"PATH"* ]]
}

@test "a shim the profile names must exist" {
  cp "$GOTG_DATA/qa-machines.json" "$TEST_TMP/machines.json"
  jq '.deck.shims += ["nonesuch"]' "$TEST_TMP/machines.json" >"$TEST_TMP/m2.json"
  qa_machines_json() { printf '%s' "$TEST_TMP/m2.json"; }
  run --separate-stderr qa_machine_env deck "$TEST_TMP/machine-bin"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no file: qa-shims/deck/nonesuch"* ]]
}

@test "a profile can name a shim by path, for a program whose own PATH prefix would win" {
  run qa_machine_env deck "$TEST_TMP/machine-bin"
  [ "$status" -eq 0 ]
  [[ "$output" == *"export SPLITSCREEN_XRANDR='$TEST_TMP/machine-bin/xrandr'"* ]]
}

@test "a Deck carries no desktop's compositor preferences into the game" {
  # WLR_RENDERER=vulkan from a desktop's own sway reached the split-screen
  # frame under the deck profile, and with the Deck's GL -- nixpkgs' mesa,
  # no NVIDIA driver -- the nested sway could find no Vulkan device and
  # never came up. A Deck sets no such thing; neither does the profile.
  run qa_machine_env deck
  [[ "$output" == *"unset WLR_RENDERER"* ]]
}

# --- the real machine first, the stand-in second --------------------------------
#
# A profile is a stand-in, and a stand-in is worth less than the machine it
# stands in for: the Deck is where the differences were found in the first
# place. So a run that names a machine looks for the real one, and only
# pretends when it cannot be had -- saying which it did, because "passed on a
# deck" and "passed pretending to be one" are two different facts.

stub_ssh() {
  export SSH_LOG="$TEST_TMP/ssh.log"
  export GOTG_SSH="$TEST_TMP/bin/ssh"
  mkdir -p "$TEST_TMP/bin"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'printf "%%s\\n" "$*" >>"$SSH_LOG"\n'
    printf 'exit "${SSH_EXIT:-0}"\n'
  } >"$GOTG_SSH"
  chmod +x "$GOTG_SSH"
}

@test "a machine with no host configured is stood in for, quietly" {
  stub_ssh
  run qa_host_for deck
  [ "$status" -ne 0 ]
  [ -z "$output" ]
}

@test "a host that answers is where the run goes" {
  stub_ssh
  export GOTG_QA_HOST_DECK="deck@192.168.0.80"
  run qa_host_for deck
  [ "$status" -eq 0 ]
  [ "$output" = "deck@192.168.0.80" ]
  SSH_EXIT=0 run qa_host_reachable "deck@192.168.0.80"
  [ "$status" -eq 0 ]
  grep -q "deck@192.168.0.80" "$SSH_LOG"
  # Asked with a short timeout and no prompting: an unreachable Deck must
  # cost seconds, not a password prompt nobody is there to answer.
  grep -q "BatchMode=yes" "$SSH_LOG"
  grep -qE "ConnectTimeout=[0-9]+" "$SSH_LOG"
}

@test "a host that does not answer is not where the run goes" {
  stub_ssh
  SSH_EXIT=255 run qa_host_reachable "deck@192.168.0.80"
  [ "$status" -ne 0 ]
}

@test "qa says which machine it actually exercised" {
  # The line a person reads to know whether this was hardware or a stand-in.
  run qa_where deck "deck@192.168.0.80"
  [ "$status" -eq 0 ]
  [[ "$output" == *"deck@192.168.0.80"* ]]
  run qa_where deck ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"standing in"* ]]
  [[ "$output" == *"deck"* ]]
}

# --- a run that can be run again ------------------------------------------------
#
# The artifacts were kept and the invocation was not: the game survived only
# as the name of a directory under env-state, and the timings only inside the
# video check. "Run that one again" meant reconstructing it from memory.

@test "a run writes down what it was" {
  run qa_record_run "$TEST_TMP/run1" usa.zelda 60fps deck 30 10 1
  [ "$status" -eq 0 ]
  local rec="$TEST_TMP/run1/run.json"
  [ -f "$rec" ]
  [ "$(jq -r .id "$rec")" = usa.zelda ]
  [ "$(jq -r .variant "$rec")" = 60fps ]
  [ "$(jq -r .machine "$rec")" = deck ]
  [ "$(jq -r .duration "$rec")" = 30 ]
  [ "$(jq -r .boot_wait "$rec")" = 10 ]
  [ "$(jq -r .bless "$rec")" = true ]
  # Which build produced it, so a result is attributable to one.
  [ -n "$(jq -r .gotg "$rec")" ]
}

@test "a run with no variant says so rather than inventing one" {
  qa_record_run "$TEST_TMP/run2" usa.zelda "" desktop 60 15 ""
  [ "$(jq -r '.variant // "null"' "$TEST_TMP/run2/run.json")" = null ]
  [ "$(jq -r .bless "$TEST_TMP/run2/run.json")" = false ]
}

@test "what was written down is what runs again" {
  qa_record_run "$TEST_TMP/run3" usa.zelda 60fps deck 30 10 1
  run qa_rerun_args "$TEST_TMP/run3"
  [ "$status" -eq 0 ]
  [ "$output" = "usa.zelda 60fps --machine deck --duration 30 --boot-wait 10" ]
}

@test "a rerun does not bless again unless asked" {
  # Blessing stores a golden frame. Doing that again by accident would
  # quietly move the reference every rerun.
  qa_record_run "$TEST_TMP/run4" usa.zelda "" deck 30 10 1
  run qa_rerun_args "$TEST_TMP/run4"
  [[ "$output" != *"--bless"* ]]
  [ "$output" = "usa.zelda --machine deck --duration 30 --boot-wait 10" ]
}

@test "the newest run is what latest means, and an unknown one is an error" {
  mkdir -p "$GOTG_STATE_DIR/qa/runs/20260101-000000-aaaa" "$GOTG_STATE_DIR/qa/runs/20260202-000000-bbbb"
  run qa_run_dir latest
  [ "$status" -eq 0 ]
  [[ "$output" == *"20260202-000000-bbbb"* ]]
  run qa_run_dir 20260101-000000-aaaa
  [ "$status" -eq 0 ]
  run --separate-stderr qa_run_dir nonesuch
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no such run"* ]]
}

# --- the overlay ---
#
# Frames the way gotg-killswitch draws over a game while the chord is held:
# one card at the top centre (8.5% of 720 is 61 px tall, exit_width 1.6 bars
# wide) with the exit ring part way closed in it. Translucent, as a real
# capture shows it -- the game through it -- over a game that keeps moving
# between the two frames graded, so nothing absolute about the card is there
# to read.

overlay_card() {
  local over="$1" alpha="$2" out="$3"
  magick "$over" \
    -fill "rgba(18,18,20,$alpha)" -draw 'rectangle 591,0 688,47' -draw 'roundrectangle 591,30 688,60 13,13' \
    -fill none -stroke 'rgb(230,40,40)' -strokewidth 5 -draw 'arc 622,12 658,48 -90,90' \
    -stroke 'rgb(156,32,32)' -strokewidth 5 -draw 'line 632,22 648,38' -draw 'line 648,22 632,38' \
    "$out"
}

overlay_frames() {
  local dir="$1"
  # A jungle: bright sky over foliage, and the same a moment later, brighter.
  magick -size 1280x720 gradient:'rgb(250,220,120)-rgb(40,110,50)' "$dir/game.png"
  magick "$dir/game.png" -modulate 112 "$dir/later.png"
  overlay_card "$dir/later.png" 0.88 "$dir/with-card.png"
  overlay_card "$dir/later.png" 0.45 "$dir/see-through.png"
  # The scene going dark all over, with no card in it.
  magick "$dir/game.png" -modulate 60 "$dir/darker.png"
  # A game that is red all over, and red where the card goes.
  magick -size 1280x720 xc:'rgb(230,30,30)' "$dir/red.png"
  overlay_card "$dir/red.png" 0.88 "$dir/red-with-card.png"
}

judge() {
  qa_overlay_judge "$(qa_overlay_signature "$1")" "$(qa_overlay_signature "$2")"
}

@test "overlay: the card and its ring over a moving game pass" {
  overlay_frames "$TEST_TMP"
  run -0 judge "$TEST_TMP/game.png" "$TEST_TMP/with-card.png"
  [ "$(jq .pass <<<"$output")" = "true" ]
}

@test "overlay: a card the game shows through still passes" {
  # usa.donkey_kong_country: ring found, card_dark 0.44 after and 0.49
  # before -- the absolute check failed a card that was there.
  overlay_frames "$TEST_TMP"
  run -0 judge "$TEST_TMP/game.png" "$TEST_TMP/see-through.png"
  [ "$(jq .pass <<<"$output")" = "true" ]
}

@test "overlay: a game with no card fails" {
  overlay_frames "$TEST_TMP"
  run -0 judge "$TEST_TMP/game.png" "$TEST_TMP/later.png"
  [ "$(jq .pass <<<"$output")" = "false" ]
}

@test "overlay: a scene going dark is not mistaken for the card" {
  overlay_frames "$TEST_TMP"
  run -0 judge "$TEST_TMP/game.png" "$TEST_TMP/darker.png"
  [ "$(jq .pass <<<"$output")" = "false" ]
  [ "$(jq '.dimmed < 0.02' <<<"$output")" = "true" ]
}

@test "overlay: red gained everywhere is not a ring" {
  overlay_frames "$TEST_TMP"
  run -0 judge "$TEST_TMP/game.png" "$TEST_TMP/red.png"
  [ "$(jq .pass <<<"$output")" = "false" ]
}

@test "overlay: over a game already red there, nothing is gained, and it fails" {
  overlay_frames "$TEST_TMP"
  run -0 judge "$TEST_TMP/red.png" "$TEST_TMP/red-with-card.png"
  [ "$(jq .pass <<<"$output")" = "false" ]
}

@test "overlay: the verdict grades it only for a run that asked" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.overlay.pass "$TEST_TMP/run/verdict.json")" = "null" ]
  # Asked for, over a recording with no overlay in it: a failure, said so.
  make_rundir "$TEST_TMP/asked" "$QA_FIX/sine.wav" "$QA_FIX/moving.mkv"
  echo '{"overlay_at": 0}' >"$TEST_TMP/asked/run.json"
  run -1 qa_verdict "$TEST_TMP/asked" 1 6
  [ "$(jq .checks.overlay.pass "$TEST_TMP/asked/verdict.json")" = "false" ]
}

@test "overlay: a missing or corrupt frame reads as no bar, not a crash" {
  run -0 qa_overlay_signature "$TEST_TMP/does-not-exist.png"
  [ "$(jq .read <<<"$output")" = "false" ]
  printf 'not a png\n' >"$TEST_TMP/corrupt.png"
  run -0 qa_overlay_signature "$TEST_TMP/corrupt.png"
  [ "$(jq .read <<<"$output")" = "false" ]
}

@test "overlay: an overlay placed past the end of the recording fails, quietly" {
  mkdir -p "$TEST_TMP/late"
  cp "$QA_FIX/moving.mkv" "$TEST_TMP/late/video.mkv"
  echo '{"overlay_at": 100}' >"$TEST_TMP/late/run.json"
  run -0 qa_overlay_verdict "$TEST_TMP/late"
  [ "$(jq .pass <<<"$output")" = "false" ]
}

@test "overlay: a recorded second that is not a number is refused before arithmetic" {
  mkdir -p "$TEST_TMP/odd"
  cp "$QA_FIX/moving.mkv" "$TEST_TMP/odd/video.mkv"
  jq -n --arg at 'a[$(touch '"$TEST_TMP"'/ran)]' '{overlay_at: $at}' >"$TEST_TMP/odd/run.json"
  run -0 qa_overlay_verdict "$TEST_TMP/odd"
  [ "$(jq .pass <<<"$output")" = "false" ]
  [ ! -e "$TEST_TMP/ran" ]
}

# --- a game as its Nix output runs it ---------------------------------------

@test "a run from a spec writes the spec down, and runs it again" {
  qa_record_run "$TEST_TMP/run5" usa.zelda "" deck 30 10 "" "" /nix/store/abc-gotg-spec-n64.usa.zelda.json
  [ "$(jq -r .spec "$TEST_TMP/run5/run.json")" = /nix/store/abc-gotg-spec-n64.usa.zelda.json ]
  run qa_rerun_args "$TEST_TMP/run5"
  [ "$output" = "--spec /nix/store/abc-gotg-spec-n64.usa.zelda.json --machine deck --duration 30 --boot-wait 10" ]
}

@test "qa refuses a spec it could not launch, before it downloads anything" {
  printf '{"version": 2}' >"$TEST_TMP/bad-spec.json"
  gotg qa --spec "$TEST_TMP/bad-spec.json"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"version 1 launch spec"* ]]
  [ ! -d "$GOTG_STATE_DIR/qa/runs" ]
}

#
# cmd_qa is a sequence of _qa_* functions sharing QA_* globals; the ones that
# decide something are asked directly, with no game, pad or compositor.

@test "qa step: arguments become the request, with the defaults for the rest" {
  _qa_parse_args usa.zelda 60fps --duration 30 --bless --machine deck --overlay-at 5
  [ "$QA_WANT" = usa.zelda ]
  [ "$QA_VARIANT" = 60fps ]
  [ "$QA_DURATION" = 30 ]
  # Empty until the game is built: its own wait, else 15 (_qa_resolve_boot_wait).
  [ -z "$QA_BOOT_WAIT" ]
  [ "$QA_BLESS" = 1 ]
  [ "$QA_MACHINE" = deck ]
  [ "$QA_OVERLAY_AT" = 5 ]
  [ -z "$QA_HELP" ]
  _qa_parse_args usa.zelda
  [ "$QA_DURATION" = 60 ] && [ "$QA_MACHINE" = desktop ] && [ -z "$QA_BLESS" ]
}

@test "qa step: a third word and an unknown flag are refused" {
  run _qa_parse_args a b c
  [ "$status" -ne 0 ]
  [[ "$output" == *"unexpected argument: c"* ]]
  run _qa_parse_args a --nope
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option: --nope"* ]]
}

@test "qa step: --help is flagged, not run" {
  run _qa_parse_args --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"usage: gotg qa"* ]]
}

@test "qa step: seconds must be whole and an overlay must fit in the run" {
  QA_WANT=x QA_MACHINE=desktop QA_BOOT_WAIT=15 QA_OVERLAY_AT="" QA_DURATION=abc
  run _qa_check_args
  [ "$status" -ne 0 ]
  [[ "$output" == *"take whole seconds"* ]]
  QA_DURATION=60 QA_OVERLAY_AT=52
  run _qa_check_args
  [ "$status" -eq 0 ]
  QA_OVERLAY_AT=53
  run _qa_check_args
  [ "$status" -ne 0 ]
  [[ "$output" == *"leaves no room for the overlay in a 60s run"* ]]
  QA_WANT=""
  QA_OVERLAY_AT=""
  run _qa_check_args
  [[ "$output" == *"usage: gotg qa"* ]]
}

@test "qa step: the real machine is chosen only when it is asked for and answers" {
  stub_ssh
  export GOTG_QA_HOST_DECK="deck@192.168.0.80"
  QA_MACHINE=desktop
  [ -z "$(_qa_choose_host)" ]
  QA_MACHINE=deck
  SSH_EXIT=0 run _qa_choose_host
  [ "$output" = "deck@192.168.0.80" ]
  SSH_EXIT=255 run --separate-stderr _qa_choose_host
  [ -z "$output" ]
  [[ "$stderr" == *"did not answer"* ]]
}

@test "qa step: a remote run is given every flag that was asked for" {
  QA_WANT=usa.zelda QA_VARIANT=60fps QA_DURATION=30 QA_BOOT_WAIT=10 QA_BLESS=1 QA_OVERLAY_AT=5
  [ "$(_qa_remote_args | tr '\n' ' ')" = "usa.zelda 60fps --duration 30 --boot-wait 10 --bless --overlay-at 5 " ]
  QA_VARIANT="" QA_BLESS="" QA_OVERLAY_AT=""
  [ "$(_qa_remote_args | tr '\n' ' ')" = "usa.zelda --duration 30 --boot-wait 10 " ]
  QA_BOOT_WAIT="" QA_ALLOW_STEAM=1
  [ "$(_qa_remote_args | tr '\n' ' ')" = "usa.zelda --duration 30 --allow-steam " ]
}

@test "qa step: the virtual pad is the last Xbox 360 identity in the list" {
  run _qa_pad_key <<<'[{"identity":"030000005e0400008e02000014010000","slot":0},
    {"identity":"030000005e0400008e02000099990000","slot":1}]'
  [ "$output" = "030000005e0400008e02000099990000/1" ]
  run _qa_pad_key <<<'[{"identity":"03000000046d0000c21600000000","slot":0}]'
  [ "$output" = "null/null" ]
}

@test "qa step: the seated pad is the only one the game sees" {
  cat >"$TEST_TMP/pads" <<'EOF'
#!/bin/sh
echo '[{"identity":"030000005e0400008e02000014010000","slot":0}]'
EOF
  chmod +x "$TEST_TMP/pads"
  export SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT="0x28de/0x1205"
  export SDL_GAMECONTROLLER_IGNORE_DEVICES="0x045e/0x028e"
  GOTG_PADS="$TEST_TMP/pads" _qa_seat_pad "$TEST_TMP"
  [ "$SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT" = "0x045e/0x028e" ]
  [ -z "${SDL_GAMECONTROLLER_IGNORE_DEVICES+x}" ]
  [ "$(jq -r '.order[0]' "$TEST_TMP/controllers.json")" = "030000005e0400008e02000014010000/0" ]
}

@test "qa step: a golden is trusted only for the timings it was blessed with" {
  printf x >"$TEST_TMP/g.png"
  jq -n '{duration: 30, boot_wait: 10}' >"$TEST_TMP/g.png.json"
  run _qa_golden_matches "$TEST_TMP/g.png" 30 10
  [ "$status" -eq 0 ]
  run _qa_golden_matches "$TEST_TMP/g.png" 60 10
  [ "$status" -ne 0 ]
  run _qa_golden_matches "$TEST_TMP/none.png" 30 10
  [ "$status" -ne 0 ]
}

@test "qa step: the report names each axis as pass, FAIL or skip" {
  run _qa_verdict_lines <<<'{"checks":{"boots":{"pass":true},"audio":{"pass":false},"graphics":{"pass":null}}}'
  [[ "$output" == *"  boots      pass"* ]]
  [[ "$output" == *"  audio      FAIL"* ]]
  [[ "$output" == *"  graphics   skip"* ]]
}

# --- a machine with no pad, sound server or GL (a container) ---

@test "no pad: no uinput node at all is a run without a pad" {
  GOTG_QA_UINPUT="$TEST_TMP/no-uinput" run -0 qa_pad_mode
  [ "$output" = none ]
  touch "$TEST_TMP/uinput"
  GOTG_QA_UINPUT="$TEST_TMP/uinput" run -0 qa_pad_mode
  [ "$output" = uinput ]
}

@test "no pad: the run says so in run.json, and a rerun still has one by default" {
  qa_record_run "$TEST_TMP/nopad" usa.zelda "" desktop 60 15 "" "" "" none
  [ "$(jq .pad "$TEST_TMP/nopad/run.json")" = false ]
  qa_record_run "$TEST_TMP/pad" usa.zelda "" desktop 60 15 ""
  [ "$(jq .pad "$TEST_TMP/pad/run.json")" = true ]
}

@test "no pad: controller and overlay are skipped, and a still screen is no failure" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/sine.wav" "$QA_FIX/still.mkv"
  echo '{"pad": false, "overlay_at": 0}' >"$TEST_TMP/run/run.json"
  run -0 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .pass "$TEST_TMP/run/verdict.json")" = true ]
  [ "$(jq .checks.controller.pass "$TEST_TMP/run/verdict.json")" = null ]
  [ "$(jq -r .checks.controller.why "$TEST_TMP/run/verdict.json")" = "no virtual pad: run gotg qa on a desktop" ]
  [ "$(jq .checks.overlay.pass "$TEST_TMP/run/verdict.json")" = null ]
}

@test "no pad: the other axes still fail" {
  make_rundir "$TEST_TMP/run" "$QA_FIX/silent.wav" "$QA_FIX/black.mkv" 139
  echo '{"pad": false}' >"$TEST_TMP/run/run.json"
  run -1 qa_verdict "$TEST_TMP/run" 1 6
  [ "$(jq .checks.boots.pass "$TEST_TMP/run/verdict.json")" = false ]
  [ "$(jq .checks.audio.pass "$TEST_TMP/run/verdict.json")" = false ]
  [ "$(jq .checks.video.pass "$TEST_TMP/run/verdict.json")" = false ]
}

@test "sound: a server that answers is used as it is" {
  make_stub "$TEST_TMP/bin/pactl" 'exit 0'
  make_stub "$TEST_TMP/bin/pulseaudio" 'touch "$TEST_TMP/started"'
  PATH="$TEST_TMP/bin:$PATH" _qa_ensure_pulse "$TEST_TMP/run"
  [ ! -e "$TEST_TMP/started" ]
  [ -z "${QA_PULSE_PID:-}" ]
}

@test "sound: with none, the run starts its own on a socket of its own" {
  # pactl answers only once the stand-in daemon is up, on the socket it was given.
  make_stub "$TEST_TMP/bin/pactl" '[ -e "$TEST_TMP/up" ] && [ "$PULSE_SERVER" = "unix:$TEST_TMP/run/pulse/native" ]'
  make_stub "$TEST_TMP/bin/pulseaudio" 'printf "%s\n" "$@" >"$TEST_TMP/args"; touch "$TEST_TMP/up"; sleep 30'
  PATH="$TEST_TMP/bin:$PATH" _qa_ensure_pulse "$TEST_TMP/run"
  [ -n "$QA_PULSE_PID" ]
  grep -q "socket=$TEST_TMP/run/pulse/native" "$TEST_TMP/args"
  qa_cleanup
  ! kill -0 "$QA_PULSE_PID" 2>/dev/null || { sleep 0.5; ! kill -0 "$QA_PULSE_PID" 2>/dev/null; }
}

@test "sound: a server that never comes up is an error naming its log" {
  make_stub "$TEST_TMP/bin/pactl" 'exit 1'
  make_stub "$TEST_TMP/bin/pulseaudio" 'echo nope >&2; exit 1'
  PATH="$TEST_TMP/bin:$PATH" run -1 _qa_ensure_pulse "$TEST_TMP/run"
  [[ "$output" == *"pulseaudio.log"* ]]
}

@test "a shell with no XDG_RUNTIME_DIR gets one in the run, private" {
  unset XDG_RUNTIME_DIR
  _qa_ensure_runtime_dir "$TEST_TMP/run"
  [ "$XDG_RUNTIME_DIR" = "$TEST_TMP/run/xdg" ]
  [ "$(stat -c %a "$XDG_RUNTIME_DIR")" = 700 ]
  XDG_RUNTIME_DIR=/somewhere _qa_ensure_runtime_dir "$TEST_TMP/run2"
  [ ! -e "$TEST_TMP/run2/xdg" ]
}

# A checkout whose library template names the default upstream and server.
fake_checkout() {
  local co="$TEST_TMP/co"
  mkdir -p "$co/templates/library" "$co/src/client"
  printf '%s\n' '{ inputs.gotg.url = "github:dscrawford/GamesOnTheGo";' \
    '  inputs.catalog.url = "file+https://gotg.dcraw.net/catalog";' \
    '  server = "https://gotg.dcraw.net"; }' >"$co/templates/library/flake.nix"
  git -C "$co" init -q
  printf '%s' "$co"
}

@test "library: a checkout with credentials and no library gets one pinned to the checkout" {
  local co
  co="$(fake_checkout)"
  mkdir -p "$GOTG_CONFIG_DIR"
  jq -n '{url: "https://gotg.example.org", token: "t"}' >"$GOTG_CONFIG_DIR/api.json"
  chmod 600 "$GOTG_CONFIG_DIR/api.json"
  make_stub "$TEST_TMP/bin/nix" 'printf "%s\n" "$*" >>"$TEST_TMP/nix.args"'
  GOTG_ROOT="$co/src/client" GOTG_NIX="$TEST_TMP/bin/nix" run -0 --separate-stderr qa_scratch_library
  [ "$output" = "$GOTG_STATE_DIR/qa/library" ]
  grep -q "gotg.url = \"git+file://$co\"" "$output/flake.nix"
  grep -q 'file+https://gotg.example.org/catalog' "$output/flake.nix"
  grep -q 'server = "https://gotg.example.org"' "$output/flake.nix"
  grep -qx "flake update --flake $output --allow-dirty-locks" "$TEST_TMP/nix.args"
}

@test "library: none is made outside a checkout, without credentials, or for a server that is not https" {
  local co
  co="$(fake_checkout)"
  GOTG_ROOT="$co/src/client" run qa_scratch_library
  [ "$status" -ne 0 ]
  mkdir -p "$GOTG_CONFIG_DIR"
  jq -n '{url: "http://gotg.example.org", token: "t"}' >"$GOTG_CONFIG_DIR/api.json"
  chmod 600 "$GOTG_CONFIG_DIR/api.json"
  GOTG_ROOT="$co/src/client" run qa_scratch_library
  [ "$status" -ne 0 ]
  jq -n '{url: "https://gotg.example.org", token: "t"}' >"$GOTG_CONFIG_DIR/api.json"
  cd "$TEST_TMP"
  GOTG_ROOT="$TEST_TMP" run qa_scratch_library
  [ "$status" -ne 0 ]
  [ ! -e "$GOTG_STATE_DIR/qa/library/flake.nix" ]
}

@test "library: one already configured is left alone" {
  export GOTG_LIBRARY="$TEST_TMP/mine"
  _qa_choose_library
  [ "$GOTG_LIBRARY" = "$TEST_TMP/mine" ]
}

# --- a run's saves are its own ---

@test "a qa run has no saves remote, so it neither pulls into nor pushes from scratch" {
  mkdir -p "$GOTG_CONFIG_DIR"
  echo '{"url": "https://example.invalid", "token": "t"}' >"$GOTG_CONFIG_DIR/api.json"
  run saves_have_remote
  [ "$status" -eq 0 ]
  GOTG_SAVES_OFFLINE=1 run saves_have_remote
  [ "$status" -eq 1 ]
}

@test "a qa run still has the service, so it can download a game it has not got" {
  mkdir -p "$GOTG_CONFIG_DIR"
  echo '{"url": "https://example.invalid", "token": "t"}' >"$GOTG_CONFIG_DIR/api.json"
  GOTG_SAVES_OFFLINE=1 run service_have
  [ "$status" -eq 0 ]
}

@test "a gotg started under a qa run keeps the run's saves directory, not the real journal's" {
  run env GOTG_SAVES_DIR="$TEST_TMP/run/saves" bash -c '. "$GOTG_LIB/common.sh" && printf %s "$GOTG_SAVES_DIR"'
  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_TMP/run/saves" ]
}

# --- Steam and the virtual pad ---

# pgrep as this machine would answer: STEAM_CMD is the steam process's
# command line (none when unset), GAMESCOPE=1 a gamescope of this user.
stub_pgrep() {
  mkdir -p "$TEST_TMP/bin"
  {
    printf '#!%s\n' "$(command -v bash)"
    printf 'printf "%%s\\n" "$*" >>"$TEST_TMP/pgrep.log"\n'
    printf 'case "$*" in\n'
    printf '  *"-x steam"*) [ -n "${STEAM_CMD:-}" ] && echo "4242 $STEAM_CMD" ;;\n'
    printf '  *gamescope*) [ "${GAMESCOPE:-0}" = 1 ] && echo 4343 ;;\n'
    printf '  *) exit 1 ;;\n'
    printf 'esac\n'
  } >"$TEST_TMP/bin/pgrep"
  chmod +x "$TEST_TMP/bin/pgrep"
  export PATH="$TEST_TMP/bin:$PATH"
}

@test "steam: which Steam, if any, would act on the pad" {
  stub_pgrep
  [ -z "$(qa_steam_seat)" ]
  STEAM_CMD="/home/deck/.local/share/Steam/ubuntu12_32/steam -steamos3 -steampal -steamdeck -gamepadui"
  [ "$(STEAM_CMD="$STEAM_CMD" qa_steam_seat)" = gamemode ]
  [ "$(STEAM_CMD="steam -silent" GAMESCOPE=1 qa_steam_seat)" = gamemode ]
  [ "$(STEAM_CMD="steam -steamos3 -steamdeck" qa_steam_seat)" = steamos ]
  [ "$(STEAM_CMD="/usr/bin/steam -silent" qa_steam_seat)" = desktop ]
  # Only this user's processes count: another seat's Steam is not ours.
  grep -q -- "-u $(id -u)" "$TEST_TMP/pgrep.log"
}

@test "steam: a run under Game Mode is refused before any pad exists" {
  stub_pgrep
  export STEAM_CMD="steam -steamos3 -steampal -steamdeck -gamepadui"
  touch "$TEST_TMP/uinput"
  export GOTG_QA_UINPUT="$TEST_TMP/uinput"
  QA_ALLOW_STEAM=""
  run --separate-stderr _qa_preflight
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"Steam is running in Game Mode"* ]]
  [[ "$stderr" == *"--allow-steam"* ]]
  STEAM_CMD="steam -steamos3 -steamdeck" run --separate-stderr _qa_steam_check
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"on SteamOS"* ]]
}

@test "steam: --allow-steam runs anyway, and a desktop Steam only warns" {
  stub_pgrep
  STEAM_CMD="steam -gamepadui" QA_ALLOW_STEAM=1 run --separate-stderr _qa_steam_check
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"--allow-steam"* ]]
  STEAM_CMD="/usr/bin/steam" QA_ALLOW_STEAM="" run --separate-stderr _qa_steam_check
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Steam is running"* ]]
  QA_ALLOW_STEAM="" run --separate-stderr _qa_steam_check
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
}

@test "steam: a container's run, with no pad, is not asked about Steam" {
  stub_pgrep
  export STEAM_CMD="steam -gamepadui"
  export GOTG_QA_UINPUT="$TEST_TMP/no-uinput"
  qa_tools_ensure() { :; }
  run --separate-stderr _qa_preflight
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"Game Mode"* ]]
}

# --- the boot wait ---

@test "boot wait: --boot-wait, else the game's own, else 15; told to the pad and run.json" {
  mkdir -p "$TEST_TMP/env/share/gotg" "$TEST_TMP/r"
  qa_record_run "$TEST_TMP/r" usa.mp4 pc deck 60 null ""
  [ "$(jq -r .boot_wait "$TEST_TMP/r/run.json")" = null ]
  [ -z "$(qa_rerun_args "$TEST_TMP/r" | grep -- --boot-wait)" ]

  export GOTG_PINNED_ENV="$TEST_TMP/env"
  QA_BOOT_WAIT=""
  _qa_resolve_boot_wait "$TEST_TMP/r"
  [ "$QA_BOOT_WAIT" = 15 ]

  echo '{"bootWait": 25}' >"$TEST_TMP/env/share/gotg/qa.json"
  QA_BOOT_WAIT=""
  _qa_resolve_boot_wait "$TEST_TMP/r" 2>/dev/null
  [ "$QA_BOOT_WAIT" = 25 ]
  [ "$(cat "$TEST_TMP/r/boot-wait")" = 25 ]
  [ "$(jq -r .boot_wait "$TEST_TMP/r/run.json")" = 25 ]

  QA_BOOT_WAIT=10
  _qa_resolve_boot_wait "$TEST_TMP/r"
  [ "$(cat "$TEST_TMP/r/boot-wait")" = 10 ]
}

@test "mash buttons: none unless the game names them, then one per line for the pad" {
  mkdir -p "$TEST_TMP/env/share/gotg" "$TEST_TMP/r"
  export GOTG_PINNED_ENV="$TEST_TMP/env"
  _qa_resolve_mash "$TEST_TMP/r"
  [ -f "$TEST_TMP/r/mash-buttons" ] && [ ! -s "$TEST_TMP/r/mash-buttons" ]

  echo '{"bootWait": 25}' >"$TEST_TMP/env/share/gotg/qa.json"
  _qa_resolve_mash "$TEST_TMP/r"
  [ ! -s "$TEST_TMP/r/mash-buttons" ]

  echo '{"mashButtons": ["b", "y"]}' >"$TEST_TMP/env/share/gotg/qa.json"
  _qa_resolve_mash "$TEST_TMP/r" 2>/dev/null
  [ "$(cat "$TEST_TMP/r/mash-buttons")" = "$(printf 'b\ny')" ]
}

@test "stick hold: empty unless the game names one" {
  mkdir -p "$TEST_TMP/env/share/gotg" "$TEST_TMP/r"
  export GOTG_PINNED_ENV="$TEST_TMP/env"
  _qa_resolve_mash "$TEST_TMP/r"
  [ -f "$TEST_TMP/r/stick-hold" ] && [ ! -s "$TEST_TMP/r/stick-hold" ]

  echo '{"bootWait": 25}' >"$TEST_TMP/env/share/gotg/qa.json"
  _qa_resolve_mash "$TEST_TMP/r"
  [ ! -s "$TEST_TMP/r/stick-hold" ]

  echo '{"stickHold": 0.08}' >"$TEST_TMP/env/share/gotg/qa.json"
  _qa_resolve_mash "$TEST_TMP/r"
  [ "$(cat "$TEST_TMP/r/stick-hold")" = 0.08 ]
}

@test "mash buttons: a name the pad lacks stops the run, naming it" {
  mkdir -p "$TEST_TMP/env/share/gotg" "$TEST_TMP/r"
  export GOTG_PINNED_ENV="$TEST_TMP/env"
  echo '{"mashButtons": ["b", "circle"]}' >"$TEST_TMP/env/share/gotg/qa.json"
  run --separate-stderr _qa_resolve_mash "$TEST_TMP/r"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"qaMashButtons names circle, which QA's pad does not have"* ]]
}
