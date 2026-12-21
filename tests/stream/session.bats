#!/usr/bin/env bats
# gotg-stream-session: what a picker started by a streaming backend inherits.
# The picker is a stub that writes down its environment; the display is a
# bare unix socket standing in for the backend's compositor.

bats_require_minimum_version 1.5.0

setup() {
  T="$BATS_TEST_TMPDIR"
  export XDG_RUNTIME_DIR="$T/run"
  mkdir -p "$XDG_RUNTIME_DIR" "$T/bin"
  export GOTG_STREAM_DIR="$XDG_RUNTIME_DIR/gotg-stream"
  export GOTG_PICKER="$T/bin/picker"
  export ENV_OUT="$T/picker.env"
  cat >"$GOTG_PICKER" <<EOF
#!$BASH
env >"\${ENV_OUT}.\${GOTG_STREAM_SESSION}"
[ -z "\${PICKER_SLEEP:-}" ] || exec sleep "\$PICKER_SLEEP"
EOF
  chmod +x "$GOTG_PICKER"
  unset DISPLAY GOTG_STREAM_TOKEN GOTG_SERVICE_URL SUNSHINE_APP_ID SDL_JOYSTICK_DISABLE_UDEV
  export WAYLAND_DISPLAY=wayland-9 GOTG_STREAM_WAIT=2
}

teardown() {
  [[ -z "${SOCK_PID:-}" ]] || kill "$SOCK_PID" 2>/dev/null || true
  pkill -f "sleep 3[0-9][0-9]" 2>/dev/null || true
  pkill -f "socket.AF_UNIX" 2>/dev/null || true
}

display_up() {
  python3 -c 'import socket,sys,time; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); time.sleep(600)' \
    "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" &
  SOCK_PID=$!
  local i
  for i in $(seq 50); do [[ -S "$XDG_RUNTIME_DIR/$WAYLAND_DISPLAY" ]] && return; sleep 0.1; done
  return 1
}

session() { run --separate-stderr "$GOTG_STREAM_SESSION_BIN" "$@"; }
picker_env() { grep "^$2=" "$ENV_OUT.$1" | cut -d= -f2-; }

@test "without a display it refuses rather than draw nowhere" {
  unset WAYLAND_DISPLAY
  session --id a
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no WAYLAND_DISPLAY or DISPLAY"* ]]
}

@test "the picker gets a runtime dir of its own and the backend's display by path" {
  display_up
  session --id a
  [ "$status" -eq 0 ]
  [ "$(picker_env a XDG_RUNTIME_DIR)" = "$GOTG_STREAM_DIR/a/runtime" ]
  [ "$(picker_env a WAYLAND_DISPLAY)" = "$XDG_RUNTIME_DIR/wayland-9" ]
  [ "$(picker_env a GOTG_UI_FULLSCREEN)" = 1 ]
  [ "$(stat -c %a "$GOTG_STREAM_DIR/a/runtime")" = 700 ]
}

@test "where no udevd runs, SDL is told to watch /dev/input itself" {
  display_up
  GOTG_UDEV_CONTROL="$T/no-udev" session --id a
  [ "$(picker_env a SDL_JOYSTICK_DISABLE_UDEV)" = 1 ]
}

@test "where udevd runs, SDL's discovery is left alone" {
  display_up
  touch "$T/udev-control"
  GOTG_UDEV_CONTROL="$T/udev-control" session --id a
  [ -z "$(picker_env a SDL_JOYSTICK_DISABLE_UDEV)" ]
}

@test "two sessions never share a danstick socket" {
  display_up
  session --id a
  session --id b
  [ "$(picker_env a XDG_RUNTIME_DIR)" != "$(picker_env b XDG_RUNTIME_DIR)" ]
}

@test "the backend's audio socket survives the move" {
  display_up
  mkdir -p "$XDG_RUNTIME_DIR/pulse"
  python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/pulse/native"
  session --id a
  [ "$(picker_env a PULSE_SERVER)" = "unix:$XDG_RUNTIME_DIR/pulse/native" ]
}

@test "a cluster token becomes a private api.json and leaves the environment" {
  display_up
  export GOTG_STREAM_TOKEN=gotg_secret GOTG_SERVICE_URL=https://gotg.example
  session --id a
  [ "$status" -eq 0 ]
  local api="$GOTG_STREAM_DIR/a/config/api.json"
  [ "$(picker_env a GOTG_CONFIG_DIR)" = "$GOTG_STREAM_DIR/a/config" ]
  [ "$(jq -r .token "$api")" = gotg_secret ]
  [ "$(jq -r .url "$api")" = https://gotg.example ]
  [ "$(stat -c %a "$api")" = 600 ]
  ! grep -q gotg_secret "$ENV_OUT.a"
}

@test "a token without a server is refused" {
  display_up
  export GOTG_STREAM_TOKEN=gotg_secret
  session --id a
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"GOTG_SERVICE_URL"* ]]
}

@test "without a token the user's own config is used" {
  display_up
  session --id a
  [ -z "$(picker_env a GOTG_CONFIG_DIR)" ]
}

@test "it waits for a display that comes up late" {
  ( sleep 0.5; display_up; wait ) &
  session --id a
  [ "$status" -eq 0 ]
}

@test "a display that never comes up is an error, not a black screen" {
  GOTG_STREAM_WAIT=1 session --id a
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no display socket"* ]]
}

@test "a live session is listed and its id cannot be taken twice" {
  display_up
  PICKER_SLEEP=300 "$GOTG_STREAM_SESSION_BIN" --id a &
  local i
  listed() { session --list && [ "$(jq -r .id <<<"$output")" = a ]; }
  for i in $(seq 50); do listed && break; sleep 0.1; done
  session --list
  [ "$(jq -r .id <<<"$output")" = a ]
  [ "$(jq -r .user <<<"$output")" = "${USER:-$(id -un)}" ]
  session --id a
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"already running"* ]]
}

@test "a finished session is swept by the next one and not listed" {
  display_up
  session --id a
  [ -f "$GOTG_STREAM_DIR/a/session.json" ]
  session --list
  [ -z "$output" ]
  session --id b
  [ ! -e "$GOTG_STREAM_DIR/a" ]
}

@test "a dead session's dir that cannot be cleared does not stop the next session" {
  # On node3 a document portal's FUSE mount in it made rm fail, and the start with it.
  display_up
  session --id a
  mkdir -p "$GOTG_STREAM_DIR/a/runtime/doc/by-app"
  chmod 500 "$GOTG_STREAM_DIR/a/runtime/doc"
  session --id b
  chmod 700 "$GOTG_STREAM_DIR/a/runtime/doc"
  [ "$status" -eq 0 ]
  [ -n "$(picker_env b XDG_RUNTIME_DIR)" ]
  [[ "$stderr" == *"could not clear $GOTG_STREAM_DIR/a; leaving it"* ]]
}

@test "--sweep removes ended sessions and keeps live ones" {
  display_up
  session --id ended
  PICKER_SLEEP=300 "$GOTG_STREAM_SESSION_BIN" --id live &
  local i
  for i in $(seq 50); do [[ -f "$GOTG_STREAM_DIR/live/session.json" ]] && break; sleep 0.1; done
  session --sweep
  [ "$status" -eq 0 ]
  [ ! -e "$GOTG_STREAM_DIR/ended" ]
  [ -f "$GOTG_STREAM_DIR/live/session.json" ]
}

@test "the backend is read from Sunshine's environment" {
  display_up
  SUNSHINE_APP_ID=3 PICKER_SLEEP=300 "$GOTG_STREAM_SESSION_BIN" --id a &
  local i
  for i in $(seq 50); do [[ -f "$GOTG_STREAM_DIR/a/session.json" ]] && break; sleep 0.1; done
  [ "$(jq -r .backend "$GOTG_STREAM_DIR/a/session.json")" = sunshine ]
}

@test "an id that could escape the sessions directory is refused" {
  display_up
  session --id ../x
  [ "$status" -ne 0 ]
}

@test "--print sunshine is an apps.json entry that runs this launcher" {
  session --print sunshine
  [ "$status" -eq 0 ]
  [ "$(jq -r .name <<<"$output")" = GOTG ]
  [[ "$(jq -r .cmd <<<"$output")" == "$(readlink -f "$GOTG_STREAM_SESSION_BIN")"*" --backend sunshine" ]]
}

@test "--print wolf is a process-runner app" {
  session --print wolf
  [ "$status" -eq 0 ]
  [[ "$output" == *'type = "process"'* ]]
  [[ "$output" == *"--backend wolf\""* ]]
}
