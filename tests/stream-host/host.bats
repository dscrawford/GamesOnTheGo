#!/usr/bin/env bats
# gotg-stream-host: a cluster host's pod against a stub service and a stub
# Wolf (stub.py). gotg-stream-session is a stub that writes down what it got.

bats_require_minimum_version 1.5.0

setup() {
  T="$BATS_TEST_TMPDIR"
  export LOG="$T/requests.jsonl" SESSION_OUT="$T/session"
  touch "$LOG"
  echo "gotg_host-token" >"$T/token"
  export GOTG_STREAM_HOST_TOKEN_FILE="$T/token" GOTG_STREAM_USER=alice
  export XDG_RUNTIME_DIR="$T/run" GOTG_STREAM_HOME="$T/home" GOTG_CALLS="$T/gotg-calls"
  mkdir -p "$XDG_RUNTIME_DIR" "$GOTG_STREAM_HOME"
  # The session's pass over this container's uinput devices: none, unless a test adds some.
  export GOTG_STREAM_INPUT_DIR="$T/devinput" GOTG_STREAM_PROC="$T/proc" GOTG_STREAM_SYS="$T/sys"
  export GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" GOTG_STREAM_MKNOD="$T/mknod-session"
  # The pod's /dev/input is an emptyDir on tmpfs; so is the test's.
  printf '99 1 0:4 / %s rw - tmpfs tmpfs rw\n' "$T" >"$T/mountinfo"
  export GOTG_STREAM_MOUNTINFO="$T/mountinfo"
  mkdir -p "$T/proc" "$T/devinput"
  echo '{}' >"$T/sysnames"
  printf '#!%s\necho "$5 $6" >"$3"\n' "$BASH" >"$T/mknod-session"
  chmod +x "$T/mknod-session"
  # Wolf's display, and a picker that notes what it was run with.
  export WAYLAND_DISPLAY=wayland-1 PICKER_OUT="$T/picker"
  python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/wayland-1"
  # The game app's gamescope, the stub in nix/checks/stream-host.nix.
  export GAMESCOPE_OUT="$T/gamescope" GOTG_STREAM_WATCH=0.1
  # Never the real /run: the GPU step works in the test's own dirs.
  export GOTG_GPU_DIR="$T/gpu" GOTG_OPENGL_DRIVER="$T/no-driver"
  export GOTG_STREAM_SHARED="$T/shared" GOTG_STREAM_WITNESS_ROUNDS=0 SDL_VIDEODRIVER=dummy GOTG_STREAM_GLX_AFTER=0
  mkdir -p "$T/bin"
  printf '#!%s\nenv >"$PICKER_OUT"\n' "$BASH" >"$T/bin/gotg-ui"
  chmod +x "$T/bin/gotg-ui"
  export PATH="$T/bin:$PATH"
  PIDS=()
}

teardown() {
  local pid
  for pid in "${PIDS[@]}"; do kill "$pid" 2>/dev/null || true; done
}

host() { run --separate-stderr "$GOTG_STREAM_HOST_BIN" "$@"; }

port_free() { ! (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null; }

stub() {
  python3 "$STUB" "$LOG" "$@" &
  PIDS+=($!)
  local i
  for i in $(seq 100); do
    if [[ "$1" == wolf ]]; then [[ -S "$2" ]] && return; else port_free "$2" || return 0; fi
    sleep 0.05
  done
  return 1
}

# The stub service on a port it binds itself: a port picked first can be bound
# by a parallel test before the stub gets to it.
service() {
  : >"$T/service.port"
  python3 "$STUB" "$LOG" service 0 >"$T/service.port" &
  PIDS+=($!)
  local i
  for i in $(seq 100); do
    # read fails until the whole line, newline included, is there.
    if read -r SERVICE_PORT <"$T/service.port" && [[ "$SERVICE_PORT" =~ ^[0-9]+$ ]]; then
      export GOTG_SERVICE_URL="http://127.0.0.1:$SERVICE_PORT"
      return 0
    fi
    sleep 0.05
  done
  return 1
}

# fake_sysfs <name> <major:minor> ...: /sys/class/input as the kernel would have it.
fake_sysfs() {
  export GOTG_STREAM_SYS="$T/sys"
  while (($#)); do
    mkdir -p "$GOTG_STREAM_SYS/class/input/$1"
    echo "$2" >"$GOTG_STREAM_SYS/class/input/$1/dev"
    shift 2
  done
}

requests() { jq -c "select(.method == \"$1\" and (.path | startswith(\"$2\")))" "$LOG"; }

wait_for() {
  local i
  for i in $(seq 150); do
    [[ -n "$(requests "$1" "$2")" ]] && return 0
    sleep 0.1
  done
  return 1
}

# Polls <command...> for up to 10 s: the condition a test asserts, not a guess at how long it takes.
until_true() {
  local i
  for i in $(seq 100); do
    "$@" && return 0
    sleep 0.1
  done
  "$@"
}
posts_over() { (($(requests POST /stream/hosts | wc -l) > $1)); }

@test "slot 0 is Wolf's own ports, so Moonlight needs no port" {
  host ports 0
  [ "$status" -eq 0 ]
  [[ "$output" == *"WOLF_HTTPS_PORT=47984"* && "$output" == *"WOLF_HTTP_PORT=47989"* ]]
  [[ "$output" == *"WOLF_CONTROL_PORT=47999"* && "$output" == *"WOLF_RTSP_SETUP_PORT=48010"* ]]
  [[ "$output" == *"WOLF_VIDEO_PING_PORT=48100"* && "$output" == *"WOLF_AUDIO_PING_PORT=48200"* ]]
}

@test "no two slots share a port, and the last still fits" {
  local all=""
  for slot in $(seq 0 17); do
    host ports "$slot"
    [ "$status" -eq 0 ]
    all+="$(sed -e 's/.*=//' -e 's/-/\n/' <<<"$output")"$'\n'
  done
  [ "$(grep -c . <<<"$all")" -eq "$(sort -u <<<"$all" | grep -c .)" ]
  [ "$(sort -n <<<"$all" | tail -1)" -le 65535 ]
  host ports 18
  [ "$status" -ne 0 ]
}

@test "a session gets a token of its own, by environment, and the session id is its" {
  service
  host session
  [ "$status" -eq 0 ]
  [ "$(requests POST /stream/sessions | jq -r .auth)" = "Bearer gotg_host-token" ]
  grep -qx "ARGS=--id 000000 --backend wolf" "$SESSION_OUT"
  grep -qx "GOTG_STREAM_TOKEN=gotg_session-token" "$SESSION_OUT"
  grep -qx "GOTG_STREAM_USER=alice" "$SESSION_OUT"
  grep -qx "GOTG_LIBRARY=/nix/var/gotg/library" "$SESSION_OUT"
  grep -q "^PATH=/nix/var/gotg/hosts/alice/bin:" "$SESSION_OUT"
  ! grep -q "gotg_host-token" "$SESSION_OUT"
}

@test "a session publishes Wolf's pad before the picker (and danstick) start" {
  service
  mkdir -p "$T/proc/77/fd" "$T/sys/devices/virtual/input/input30/event18" "$T/sys/devices/virtual/input/input30/js0"
  ln -s /dev/uinput "$T/proc/77/fd/12"
  echo 13:82 >"$T/sys/devices/virtual/input/input30/event18/dev"
  echo 13:0 >"$T/sys/devices/virtual/input/input30/js0/dev"
  echo '{"77:12":"input30"}' >"$T/sysnames"
  host session
  [ "$status" -eq 0 ]
  grep -qx "NODES_AT_START=event18 js0" "$SESSION_OUT"
  [ "$(cat "$T/devinput/event18")" = "13 82" ]
}

@test "a session runs the picker in gamescope on Wolf's display, at the stream's size" {
  service
  GAMESCOPE_WIDTH=1280 GAMESCOPE_HEIGHT=800 GAMESCOPE_REFRESH=60 SESSION_RUNS_PICKER=1 DISPLAY=:9 host session
  [ "$status" -eq 0 ]
  grep -qx "ARGS=--id 000000 --backend wolf" "$SESSION_OUT"
  grep -q "^ARGS=--backend wayland -W 1280 -H 800 -w 1280 -h 800 -r 60 -f -- .*/gotg-stream-host picker-play$" "$GAMESCOPE_OUT"
  # gamescope's own Xwayland, not anything the app inherited.
  ! grep -q "^DISPLAY=" "$GAMESCOPE_OUT"
  [ -e "$PICKER_OUT" ]
}

@test "inside gamescope the picker is an X client of it, not of Wolf's compositor" {
  service
  GAMESCOPE_DISPLAY=:7 SESSION_RUNS_PICKER=1 host session
  [ "$status" -eq 0 ]
  grep -qx "DISPLAY=:7" "$PICKER_OUT"
  ! grep -q "^WAYLAND_DISPLAY=" "$PICKER_OUT"
  # On the GPU: nothing of the software mesa cage needed.
  ! grep -qE "^(GOTG_FOREIGN_GL|LIBGL_ALWAYS_SOFTWARE|GOTG_OVERLAY_DISPLAY|WLR_RENDERER)=" "$PICKER_OUT"
}

@test "the picker's gamescope gets what gpu found for the node's driver" {
  service
  mkdir -p "$T/gpu"
  echo "VK_DRIVER_FILES=$T/gpu/nvidia_icd.json" >"$T/gpu/env"
  SESSION_RUNS_PICKER=1 host session
  [ "$status" -eq 0 ]
  grep -qx "VK_DRIVER_FILES=$T/gpu/nvidia_icd.json" "$GAMESCOPE_OUT"
  grep -qx "VK_DRIVER_FILES=$T/gpu/nvidia_icd.json" "$PICKER_OUT"
}

@test "the picker's session says what GLX its X11 has" {
  service
  SESSION_RUNS_PICKER=1 host session
  [[ "$stderr" == *"GLX: no X display in this session"* ]]
}

@test "inside gamescope nothing autolaunches a session bus: the pod has none" {
  service
  SESSION_RUNS_PICKER=1 host session
  [ "$status" -eq 0 ]
  grep -qx "DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null" "$PICKER_OUT"
  grep -qx "DBUS_SESSION_BUS_ADDRESS=unix:path=/dev/null" "$GAMESCOPE_OUT"
}

@test "what outlived a session is ended and its mounts let go, and nothing else" {
  # node3, #109: an autolaunched dbus-daemon and its portals outlived the picker,
  # held Wolf's pipe to the app and a FUSE mount the next session could not clear.
  service
  local p="$T/fakeproc" rt="$XDG_RUNTIME_DIR/gotg-stream/000000/runtime"
  mkdir -p "$p/201" "$p/202" "$p/203"
  printf 'HOME=/x\0XDG_RUNTIME_DIR=%s\0' "$rt" >"$p/201/environ"
  printf 'XDG_RUNTIME_DIR=%s\0' "$rt" >"$p/202/environ"
  printf 'XDG_RUNTIME_DIR=%s\0' "${rt}x" >"$p/203/environ"
  echo dbus-daemon >"$p/201/comm"
  echo xdg-document-portal >"$p/202/comm"
  printf '#!%s\necho "$*" >>"%s/kills"\n' "$BASH" "$T" >"$T/kill"
  printf '#!%s\necho "$*" >>"%s/umounts"\n' "$BASH" "$T" >"$T/umount"
  chmod +x "$T/kill" "$T/umount"
  printf '99 1 0:4 / %s rw - tmpfs tmpfs rw\n120 99 0:50 / %s/doc rw - fuse.portal portal rw\n121 99 0:51 / %sx/doc rw - fuse.portal portal rw\n' \
    "$T" "$rt" "$rt" >"$T/mountinfo"
  sleep 0.3 &
  GOTG_STREAM_PROC="$p" GOTG_STREAM_KILL="$T/kill" GOTG_STREAM_UMOUNT="$T/umount" GOTG_STREAM_REAP_GRACE=0 \
    host revoke-after $! alice-stream-000000
  [ "$(cat "$T/kills")" = $'-TERM 201 202\n-KILL 201 202' ]
  [ "$(cat "$T/umounts")" = "-l $rt/doc" ]
  [[ "$stderr" == *"alice-stream-000000 left dbus-daemon(201) xdg-document-portal(202); ending them"* ]]
}

@test "a saves push the session left is waited for, not ended, before its token goes" {
  # The menu's Exit: the kill switch stops the game, then runs gotg saves push
  # in the session's runtime dir; the reaper killed it about a second later.
  service
  local p="$T/fakeproc" rt="$XDG_RUNTIME_DIR/gotg-stream/000000/runtime"
  sleep 1.5 &
  local push=$!
  mkdir -p "$p/201" "$p/$push"
  printf 'XDG_RUNTIME_DIR=%s\0' "$rt" >"$p/201/environ"
  printf 'XDG_RUNTIME_DIR=%s\0' "$rt" >"$p/$push/environ"
  echo dbus-daemon >"$p/201/comm"
  echo gotg >"$p/$push/comm"
  printf '/x/bin/gotg\0saves\0push\0n64/usa.zelda\0' >"$p/$push/cmdline"
  printf '#!%s\necho "$*" >>"%s/kills"\n' "$BASH" "$T" >"$T/kill"
  chmod +x "$T/kill"
  sleep 0.1 &
  GOTG_STREAM_PROC="$p" GOTG_STREAM_KILL="$T/kill" GOTG_STREAM_REAP_GRACE=0 \
    host revoke-after $! alice-stream-000000
  [ "$(cat "$T/kills")" = $'-TERM 201\n-KILL 201' ]
  # Revoked only once the push had finished.
  ! kill -0 "$push" 2>/dev/null
  [ -n "$(requests DELETE /stream/sessions/alice-stream-000000)" ]
}

@test "a leftover whose environment is past a pipe's buffer is still found" {
  # pipefail: grep -q left at its match, tr died of SIGPIPE, and the pipeline failed.
  service
  local p="$T/fakeproc" rt="$XDG_RUNTIME_DIR/gotg-stream/000000/runtime"
  mkdir -p "$p/201"
  { printf 'XDG_RUNTIME_DIR=%s\0' "$rt"; head -c 200000 /dev/zero | tr '\0' x; printf '\0'; } >"$p/201/environ"
  echo xdg-document-portal >"$p/201/comm"
  printf '#!%s\necho "$*" >>"%s/kills"\n' "$BASH" "$T" >"$T/kill"
  chmod +x "$T/kill"
  sleep 0.1 &
  GOTG_STREAM_PROC="$p" GOTG_STREAM_KILL="$T/kill" GOTG_STREAM_REAP_GRACE=0 \
    host revoke-after $! alice-stream-000000
  [ "$(cat "$T/kills")" = $'-TERM 201\n-KILL 201' ]
}

@test "a session waits for Wolf's display, and gives up on one that never comes" {
  service
  rm "$XDG_RUNTIME_DIR/wayland-1"
  (sleep 1 && python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$XDG_RUNTIME_DIR/wayland-1") &
  SESSION_RUNS_PICKER=1 host session
  [ "$status" -eq 0 ] && [ -e "$GAMESCOPE_OUT" ]
  rm "$XDG_RUNTIME_DIR/wayland-1" "$GAMESCOPE_OUT"
  SESSION_RUNS_PICKER=1 GOTG_STREAM_WAIT=1 host session
  [ "$status" -ne 0 ] && [[ "$stderr" == *"no display socket at $XDG_RUNTIME_DIR/wayland-1"* ]]
  [ ! -e "$GAMESCOPE_OUT" ]
}

@test "a session pins the library's GOTG to the image's, and leaves a matching one alone" {
  service
  local lib="$T/library"
  mkdir -p "$lib"
  echo '{"nodes":{"gotg":{"locked":{"rev":"0000000000000000000000000000000000000000"}}}}' >"$lib/flake.lock"
  printf '#!%s\necho "$*" >>"%s/nix-calls"\n' "$BASH" "$T" >"$T/nix"
  chmod +x "$T/nix"
  GOTG_LIBRARY="$lib" GOTG_NIX="$T/nix" GOTG_STREAM_REV=1111111111111111111111111111111111111111 host session
  [ "$status" -eq 0 ]
  [ "$(cat "$T/nix-calls")" = "flake lock --override-input gotg tarball+$GOTG_SERVICE_URL/source/1111111111111111111111111111111111111111 $lib" ]
  rm "$T/nix-calls"
  GOTG_LIBRARY="$lib" GOTG_NIX="$T/nix" GOTG_STREAM_REV=0000000000000000000000000000000000000000 host session
  [ "$status" -eq 0 ]
  [ ! -e "$T/nix-calls" ]
}

@test "a session keeps its state in the PVC's home and fetches a catalog it lacks, with its own token" {
  service
  XDG_STATE_HOME=/root/.local/state host session
  [ "$status" -eq 0 ]
  grep -qx "HOME=$T/home" "$SESSION_OUT"
  ! grep -q "^XDG_STATE_HOME=" "$SESSION_OUT"
  [ -s "$T/home/.local/state/gotg/manifest.json" ]
  [ "$(grep -c '^refresh ' "$GOTG_CALLS")" -eq 1 ]
  grep -q "HOME=$T/home" "$GOTG_CALLS"
  local netrc
  netrc="$(sed -n 's/^netrc-file = //p' "$SESSION_OUT")"
  [ "$netrc" = "$XDG_RUNTIME_DIR/gotg-stream-host/alice-stream-000000.netrc" ]
  grep -q "netrc-file = $netrc" "$GOTG_CALLS"
  # Read by the session as it started: the watcher may already have removed it.
  grep -qx "NETRC_AT_START=machine 127.0.0.1 login gotg password gotg_session-token 600" "$SESSION_OUT"
  # Exited: the watcher revokes the token and takes the netrc with it.
  wait_for DELETE /stream/sessions/alice-stream-000000
  until_true test ! -e "$netrc"
}

@test "a session whose home has a catalog starts without fetching one" {
  service
  mkdir -p "$T/home/.local/state/gotg"
  echo '{"version":2,"games":[]}' >"$T/home/.local/state/gotg/manifest.json"
  host session
  [ "$status" -eq 0 ]
  [ ! -e "$GOTG_CALLS" ]
}

@test "a session with no catalog to be had says so and starts no picker" {
  service
  GOTG_REFRESH_FAILS=1 host session
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no catalog could be fetched"* ]]
  [ ! -e "$SESSION_OUT" ]
  wait_for DELETE /stream/sessions/alice-stream-000000
}

@test "a session refuses a default home that is not the PVC's, before asking for a token" {
  service
  unset GOTG_STREAM_HOME
  host session
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"/home/retro is not mounted"* ]]
  [ -z "$(requests POST /stream/sessions)" ]
}

@test "Wolf starts with nvrtc, so its NVENC pipelines can be built" {
  cat >"$T/entrypoint" <<EOF
#!$BASH
echo "GST_CUDA_NVRTC_LIBNAME=\$GST_CUDA_NVRTC_LIBNAME"
EOF
  chmod +x "$T/entrypoint"
  echo '{}' >"$T/sysnames"
  WOLF_ENTRYPOINT="$T/entrypoint" GOTG_STREAM_INPUT_DIR="$T/input" GOTG_STREAM_NODES_ONCE=1 \
    GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" host wolf
  [ "$status" -eq 0 ]
  [ "$output" = "GST_CUDA_NVRTC_LIBNAME=$NVRTC_LIB" ]
}

@test "Wolf starts without zero copy, even though its image says TRUE" {
  cat >"$T/entrypoint" <<EOF
#!$BASH
echo "WOLF_USE_ZERO_COPY=\$WOLF_USE_ZERO_COPY"
EOF
  chmod +x "$T/entrypoint"
  echo '{}' >"$T/sysnames"
  WOLF_ENTRYPOINT="$T/entrypoint" GOTG_STREAM_INPUT_DIR="$T/input" GOTG_STREAM_NODES_ONCE=1 \
    GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" host wolf
  [ "$status" -eq 0 ] && [ "$output" = "WOLF_USE_ZERO_COPY=FALSE" ]
  # Wolf's image sets it TRUE; that is overruled, and only GOTG_WOLF_ZERO_COPY gives it back.
  WOLF_USE_ZERO_COPY=TRUE WOLF_ENTRYPOINT="$T/entrypoint" GOTG_STREAM_INPUT_DIR="$T/input" GOTG_STREAM_NODES_ONCE=1 \
    GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" host wolf
  [ "$output" = "WOLF_USE_ZERO_COPY=FALSE" ]
  GOTG_WOLF_ZERO_COPY=TRUE WOLF_ENTRYPOINT="$T/entrypoint" GOTG_STREAM_INPUT_DIR="$T/input" GOTG_STREAM_NODES_ONCE=1 \
    GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" host wolf
  [ "$output" = "WOLF_USE_ZERO_COPY=TRUE" ]
}

@test "a session's token is revoked once it ends, even killed with its group" {
  service
  SESSION_SLEEP=300 setsid "$GOTG_STREAM_HOST_BIN" session &
  local pid=$!
  sleep 1 # lint: sleep-ok a live session's token must not be revoked; this is how long it is given
  [ -z "$(requests DELETE /stream/sessions/)" ]
  kill -KILL -- "-$pid"
  wait_for DELETE /stream/sessions/alice-stream-000000
}

@test "a refused session starts nothing" {
  STUB_REFUSE=1 service
  host session
  [ "$status" -ne 0 ]
  [ ! -e "$SESSION_OUT" ]
}

@test "a sweep revokes every session token the user holds, as a pod starts" {
  STUB_SESSIONS='["alice-stream-0000aa","alice-stream-0000bb"]' service
  host sweep
  [ "$status" -eq 0 ]
  [ "$(requests DELETE /stream/sessions/ | jq -r .path | sort | paste -sd' ')" = \
    "/stream/sessions/alice-stream-0000aa /stream/sessions/alice-stream-0000bb" ]
}

@test "the Wolf config is TOML, runs this user's session, and is written once" {
  host wolf-config "$T/wolf"
  [ "$status" -eq 0 ]
  local cfg="$T/wolf/cfg/config.toml"
  python3 - "$cfg" <<'EOF'
import sys, tomllib
cfg = tomllib.load(open(sys.argv[1], "rb"))
(profile,) = cfg["profiles"]
assert profile["id"] == "moonlight-profile-id"
picker, game = profile["apps"]
for app, title, command in ((picker, "GOTG", "session"), (game, "GOTG game", "game")):
    assert app["title"] == title and app["start_virtual_compositor"] and app["start_audio_server"]
    assert app["runner"] == {"type": "process", "run_cmd": f"/nix/var/gotg/hosts/alice/bin/gotg-stream-host {command}"}
assert cfg["hostname"] == "GOTG alice" and cfg["config_version"] == 7 and cfg["uuid"]
assert cfg["gstreamer"]["video"]["defaults"]["nvcodec"], "the encoder pipelines came along"
EOF
  echo '# paired since' >>"$cfg"
  host wolf-config "$T/wolf"
  [ "$(tail -1 "$cfg")" = "# paired since" ]
}

@test "the heartbeat registers this user's host on this slot's port, only while Wolf answers" {
  service
  export GOTG_STREAM_SLOT=3 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_GPU="GTX 1080 Ti" GOTG_STREAM_HEARTBEAT=0.2
  "$GOTG_STREAM_HOST_BIN" beat 2>/dev/null &
  PIDS+=($!)
  sleep 1 # lint: sleep-ok no beat may go out before Wolf answers; this is how long it is given
  [ -z "$(requests POST /stream/hosts)" ]
  stub serverinfo 50989
  wait_for POST /stream/hosts
  [ "$(requests POST /stream/hosts | head -1 | jq -c '.body | fromjson')" = \
    '{"name":"cluster","backend":"wolf","address":"192.168.0.6","port":50989,"gpu":"GTX 1080 Ti","capacity":2,"gate":51289,"protocol":1,"platforms":["n64","3ds"],"busy":"","games_hash":"","builds_on_play":true}' ]
  [ "$(requests POST /stream/hosts | head -1 | jq -r .auth)" = "Bearer gotg_host-token" ]
}

@test "the heartbeat says once that it registered, after saying Wolf was not up yet" {
  service
  export GOTG_STREAM_SLOT=2 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  sleep 0.5 # lint: sleep-ok Wolf comes up after the beat has started
  stub serverinfo 49989
  wait_for POST /stream/hosts
  until_true posts_over 2
  grep -q "Wolf is not answering on 49989" "$T/beat.log"
  [ "$(grep -c "registered cluster (192.168.0.6:49989) for alice" "$T/beat.log")" -eq 1 ]
}

@test "a refused heartbeat logs the service's reason, not a bare status" {
  STUB_REFUSE=1 service
  export GOTG_STREAM_SLOT=4 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2
  stub serverinfo 51989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for POST /stream/hosts
  until_true grep -q "POST /stream/hosts: 403 refused" "$T/beat.log"
  ! grep -q "registered" "$T/beat.log"
}

@test "a missed heartbeat is tried again in seconds, not a minute later" {
  STUB_REFUSE=1 service
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=60 GOTG_STREAM_RETRY=0.3
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for POST /stream/hosts
  until_true posts_over 2
}

@test "inputs makes no node, even for what Wolf names: it only says what Wolf said" {
  local dir="$T/input" events="$T/events"
  mkdir -p "$dir"
  touch "$dir/event18"
  fake_sysfs event21 13:85 event3 13:67 mice 13:63
  # Whatever a plug names, node3's own devices included, is said, not made.
  cat >"$events" <<'EOF'
event: wolf::core::events::PlugDeviceEvent
data: {"session_id":"1","udev_events":[{"ACTION":"add","DEVNAME":"/dev/input/event21","MAJOR":"0","MINOR":"0"},{"ACTION":"add","DEVNAME":"/dev/input/event3"},{"ACTION":"add","DEVNAME":"/dev/input/mice"},{"ACTION":"add","DEVNAME":"/dev/hidraw2","MAJOR":"244","MINOR":"2"},{"ACTION":"add","DEVNAME":"/dev/input/../../etc/x","MAJOR":"1","MINOR":"1"}],"udev_hw_db_entries":[]}

event: wolf::core::events::UnplugDeviceEvent
data: {"session_id":"1","udev_events":[{"ACTION":"remove","DEVNAME":"/dev/input/event18"}],"udev_hw_db_entries":[]}

EOF
  STUB_EVENTS="$events" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  GOTG_STREAM_INPUT_DIR="$dir" "$GOTG_STREAM_HOST_BIN" inputs 2>"$T/inputs.log" &
  PIDS+=($!)
  until_true grep -q "session 1: Wolf says add /dev/input/event21 (13:85)" "$T/inputs.log"
  until_true test "$(ls "$dir")" = "event18"
  until_true grep -q "session 1: Wolf says add /dev/input/mice (13:63)" "$T/inputs.log"
  until_true grep -q "session 1: Wolf says remove /dev/input/event18" "$T/inputs.log"
  ! grep -q "etc/x\|hidraw" "$T/inputs.log"
}

@test "node3's nodes are gone before Wolf's cont-init stats them, not while" {
  local dir="$T/input"
  mkdir -p "$dir" "$T/proc"
  # As the runtime leaves a privileged container's /dev/input at every start.
  touch "$dir/event0" "$dir/event1" "$dir/mice"
  printf '100 1 0:5 / %s rw - tmpfs input rw\n' "$dir" >"$T/mountinfo"
  # Wolf's 15-setup_devices.sh: ensure-groups over the event nodes it globbed.
  cat >"$T/entrypoint" <<EOF
#!$BASH
set -e
for dev in $dir/event*; do
  if [ -e "\$dev" ]; then sleep 0.5; stat -c %g "\$dev" >/dev/null; echo "group of \$dev"; fi
done
echo "init done"
EOF
  chmod +x "$T/entrypoint"
  echo '{}' >"$T/sysnames"
  WOLF_ENTRYPOINT="$T/entrypoint" GOTG_STREAM_INPUT_DIR="$dir" GOTG_STREAM_PROC="$T/proc" \
    GOTG_STREAM_MOUNTINFO="$T/mountinfo" GOTG_STREAM_NODES_ONCE=1 GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" host wolf
  [ "$status" -eq 0 ]
  [ "${lines[-1]}" = "init done" ]
  [ -z "$(ls "$dir")" ]
}

@test "nodes publishes exactly the uinput devices this container's processes made, and drops them when they go" {
  local proc="$T/proc" sys="$T/sys" dir="$T/input"
  # pid 10 (danstick) holds two uinput fds, pid 11 (Wolf) one, pid 12 only a tty.
  mkdir -p "$proc/10/fd" "$proc/11/fd" "$proc/12/fd" "$proc/self"
  ln -s /dev/uinput "$proc/10/fd/5"; ln -s /dev/uinput "$proc/10/fd/6"
  ln -s /dev/uinput "$proc/11/fd/9"; ln -s /dev/pts/0 "$proc/12/fd/0"
  for dev in input40:event19:13:83:js1:13:1 input41:event20:13:84:js2:13:2 input42:event18:13:82:js0:13:0 input43:event22:13:86:js4:13:4; do
    IFS=: read -r input e emaj emin j jmaj jmin <<<"$dev"
    mkdir -p "$sys/devices/virtual/input/$input/$e" "$sys/devices/virtual/input/$input/$j"
    echo "$emaj:$emin" >"$sys/devices/virtual/input/$input/$e/dev"
    echo "$jmaj:$jmin" >"$sys/devices/virtual/input/$input/$j/dev"
  done
  # input43 is another pod's: on the node's sysfs, held by no fd this /proc shows.
  echo '{"10:5":"input40","10:6":"input41","11:9":"input42"}' >"$T/sysnames"
  # And node3's own, however they got here: never this pod's to keep.
  mkdir -p "$dir"
  touch "$dir/event3" "$dir/mice" "$dir/mouse0" "$dir/event22"
  printf '#!%s\necho "$5 $6" >"$3"\n' "$BASH" >"$T/mknod"
  chmod +x "$T/mknod"
  GOTG_STREAM_PROC="$proc" GOTG_STREAM_SYS="$sys" GOTG_STREAM_INPUT_DIR="$dir" GOTG_STREAM_MKNOD="$T/mknod" \
    GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" GOTG_STREAM_NODES_EVERY=0.1 "$GOTG_STREAM_HOST_BIN" nodes 2>"$T/nodes.log" &
  PIDS+=($!)
  nodes_are() { [ "$(ls "$dir" | sort | paste -sd' ')" = "$1" ]; }
  until_true nodes_are "event18 event19 event20 js0 js1 js2"
  [ "$(cat "$dir/event19")" = "13 83" ] && [ "$(cat "$dir/js0")" = "13 0" ]
  grep -q "add $dir/event19 (13:83) for input40, pid 10" "$T/nodes.log"
  grep -q "remove $dir/mice: not this pod's" "$T/nodes.log"
  # Something puts one back: it goes again.
  touch "$dir/event5"
  until_true test ! -e "$dir/event5"
  # danstick closes a clone: its nodes go; the others stay.
  rm "$proc/10/fd/6"
  until_true nodes_are "event18 event19 js0 js1"
  grep -q "remove $dir/event20" "$T/nodes.log"
}

@test "inputs says when Wolf plugged a pad it found no nodes for" {
  local events="$T/events"
  cat >"$events" <<'EOF'
event: wolf::core::events::PlugDeviceEvent
data: {"session_id":"7","udev_events":[],"udev_hw_db_entries":[]}

EOF
  STUB_EVENTS="$events" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  GOTG_STREAM_INPUT_DIR="$T/input" "$GOTG_STREAM_HOST_BIN" inputs 2>"$T/inputs.log" &
  PIDS+=($!)
  until_true grep -q "Wolf's events ended" "$T/inputs.log"
  grep -q "session 7: add named no /dev/input node" "$T/inputs.log"
}

@test "nodes removes nothing where /dev/input is not the pod's own tmpfs (node3's devtmpfs)" {
  local dir="$T/input"
  mkdir -p "$dir" "$T/proc"
  touch "$dir/event3"
  printf '100 1 0:5 / %s rw,nosuid - devtmpfs devtmpfs rw\n' "$dir" >"$T/mountinfo-devtmpfs"
  GOTG_STREAM_INPUT_DIR="$dir" GOTG_STREAM_MOUNTINFO="$T/mountinfo-devtmpfs" GOTG_STREAM_NODES_ONCE=1 \
    "$GOTG_STREAM_HOST_BIN" nodes 2>"$T/nodes.log"
  [ -e "$dir/event3" ]
  grep -q "$dir is on devtmpfs, not the pod's tmpfs: adding only, removing nothing" "$T/nodes.log"
}

@test "every paired client gets Xbox pads, once" {
  local events="$T/events"
  : >"$events"
  STUB_EVENTS="$events" STUB_CLIENTS='[
    {"client_id":"42","settings":{"controllers_override":[]}},
    {"client_id":"43","settings":{"controllers_override":["XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX","XBOX"]}}
  ]' stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  GOTG_STREAM_INPUT_DIR="$T/input" "$GOTG_STREAM_HOST_BIN" inputs 2>/dev/null &
  PIDS+=($!)
  wait_for POST /api/v1/clients/settings
  [ "$(requests POST /api/v1/clients/settings | head -1 | jq -c '.body | fromjson | [.client_id, (.settings.controllers_override | unique), (.settings.controllers_override | length)]')" = \
    '["42",["XBOX"],16]' ]
  [ -z "$(requests POST /api/v1/clients/settings | jq -r '.body | fromjson | select(.client_id == "43")')" ]
}

@test "pairing completes the one Moonlight waiting, with its PIN" {
  STUB_PENDING='[{"pair_secret":"abc123","client_ip":"192.168.0.40"}]' stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  host pair 1234
  [ "$status" -eq 0 ]
  [ "$(requests POST /api/v1/pair/client | jq -c '.body | fromjson')" = '{"pair_secret":"abc123","pin":"1234"}' ]
  [ "$(requests POST /api/v1/clients/settings | jq -r '.body | fromjson | .client_id')" = 42 ]
}

@test "pairing refuses a bad PIN, nobody waiting, and two waiting" {
  STUB_PENDING='[]' stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  host pair 12a4
  [ "$status" -ne 0 ]
  host pair 1234
  [ "$status" -ne 0 ] && [[ "$stderr" == *"no Moonlight is waiting"* ]]
  kill "${PIDS[@]}" && rm -f "$XDG_RUNTIME_DIR/wolf.sock"
  STUB_PENDING='[{"pair_secret":"a","client_ip":"1.1.1.1"},{"pair_secret":"b","client_ip":"2.2.2.2"}]' \
    stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  host pair 1234
  [ "$status" -ne 0 ] && [[ "$stderr" == *"2 Moonlights are waiting"* ]]
  [ -z "$(requests POST /api/v1/pair/client)" ]
}

@test "every service call works with no temporary directory, as in the image before it had /tmp" {
  STUB_SESSIONS='["alice-stream-0000aa"]' service
  export TMPDIR="$T/no-such-dir"
  host sweep
  [ "$status" -eq 0 ]
  [ -n "$(requests DELETE /stream/sessions/alice-stream-0000aa)" ]
  host session
  [ "$status" -eq 0 ]
  grep -qx "GOTG_STREAM_TOKEN=gotg_session-token" "$SESSION_OUT"
  GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2 "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  stub serverinfo 47989
  wait_for POST /stream/hosts
  ! grep -q "mktemp\|no answer\|missed" "$T/beat.log"
}

@test "a refused call still logs the service's reason, with no temporary directory" {
  STUB_REFUSE=1 service
  TMPDIR="$T/no-such-dir" host sweep
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"GET /stream/sessions: 403 refused"* ]]
}

@test "the bridge serves this slot's gate and UDP ports, offers the node's address and pairs through Wolf's socket" {
  printf '#!%s\n{ echo "ARGS=$*"; env; } >"%s"\n' "$BASH" "$T/bridge.out" >"$T/bridge"
  chmod +x "$T/bridge"
  export GOTG_STREAM_BRIDGE="$T/bridge" GOTG_BRIDGE_STATE="$T/bridge-state"
  export GOTG_STREAM_SLOT=1 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_SERVICE_URL=http://127.0.0.1:1
  host bridge
  [ "$status" -eq 0 ]
  grep -qx "ARGS=serve --port 49289 --bridge-port 49290 --udp 49299-49308 --address 192.168.0.6 --host-port 48989 --wolf $XDG_RUNTIME_DIR/wolf.sock" "$T/bridge.out"
  grep -qx "GOTG_STREAM_HOST_NAME=cluster" "$T/bridge.out"
  grep -qx "GOTG_STREAM_HOST_TOKEN_FILE=$T/token" "$T/bridge.out"
  grep -qx "GOTG_BRIDGE_STATE=$T/bridge-state" "$T/bridge.out"
  [ -d "$T/bridge-state" ]
}

@test "the bridge offers browsers the node's tailnet address too, from GOTG_STREAM_EXTRA_ADDRESSES" {
  printf '#!%s\necho "ARGS=$*" >"%s"\n' "$BASH" "$T/bridge.out" >"$T/bridge"
  chmod +x "$T/bridge"
  export GOTG_STREAM_BRIDGE="$T/bridge" GOTG_BRIDGE_STATE="$T/bridge-state"
  export GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_EXTRA_ADDRESSES=100.74.183.90 GOTG_SERVICE_URL=http://127.0.0.1:1
  host bridge
  [ "$status" -eq 0 ]
  grep -q -- "--address 192.168.0.6,100.74.183.90 --host-port" "$T/bridge.out"
}

@test "the bridge will not start without the node's address" {
  export GOTG_STREAM_BRIDGE=/bin/false GOTG_SERVICE_URL=http://127.0.0.1:1
  unset GOTG_STREAM_ADDRESS
  host bridge
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no GOTG_STREAM_ADDRESS"* ]]
}

# --- "GOTG game": one requested game in gamescope (docs/streaming-per-game.md §9) ---

ZELDA='{"id":"00000000000000aa","game":"n64/usa.zelda","variant":"hd","version":"1.1","state":"claimed"}'

states() { requests POST /stream/requests/00000000000000aa | jq -c '.body | fromjson | [.state, .reason]'; }

@test "the Wolf config of a pod from before the game app gains it once, and keeps what Wolf wrote" {
  mkdir -p "$T/wolf/cfg"
  printf 'paired_clients = []\n\n[[profiles]]\nid = "moonlight-profile-id"\n\n[[profiles.apps]]\ntitle = "GOTG"\n\n[gstreamer]\nx = 1\n' \
    >"$T/wolf/cfg/config.toml"
  host wolf-config "$T/wolf"
  host wolf-config "$T/wolf"
  [ "$status" -eq 0 ]
  python3 - "$T/wolf/cfg/config.toml" <<'PY'
import sys, tomllib
cfg = tomllib.load(open(sys.argv[1], "rb"))
(profile,) = cfg["profiles"]
assert [a["title"] for a in profile["apps"]] == ["GOTG", "GOTG game"], profile
assert profile["apps"][1]["runner"]["run_cmd"].endswith("gotg-stream-host game")
assert cfg["gstreamer"] == {"x": 1}
PY
}

@test "a game app started from Moonlight's own list says so on the stream, and mints no token" {
  service
  SDL_VIDEODRIVER=dummy GOTG_STREAM_NOTICE_SECONDS=0 host game
  [ "$status" -eq 0 ]
  [ -n "$(requests POST /stream/requests/claim)" ]
  [ "$(requests POST /stream/requests/claim | jq -c '.body | fromjson')" = '{"host":"cluster"}' ]
  grep -q '^ARGS=.* -- .*/python3 -I .*notice.py Pick a game on your device$' "$GAMESCOPE_OUT"
  [ -z "$(requests POST /stream/sessions)" ]
}

@test "a claimed game plays in gamescope at the stream's size, with its variant and version" {
  STUB_REQUEST="$ZELDA" service
  GAMESCOPE_WIDTH=1920 GAMESCOPE_HEIGHT=1080 GAMESCOPE_REFRESH=60 SESSION_RUNS_PICKER=1 DISPLAY=:9 PLAY_SLEEP=2 host game
  [ "$status" -eq 0 ]
  grep -q "^ARGS=--backend wayland -W 1920 -H 1080 -w 1920 -h 1080 -r 60 -f -- .*/gotg-stream-host game-play$" "$GAMESCOPE_OUT"
  # Its X11 is gamescope's own Xwayland, not anything the app inherited.
  ! grep -q "^DISPLAY=" "$GAMESCOPE_OUT"
  grep -q "^play n64/usa.zelda hd --version 1.1 HOME=$GOTG_STREAM_HOME " "$GOTG_CALLS"
  grep -qx "ARGS=--id 000000 --backend wolf" "$SESSION_OUT"
  wait_for DELETE /stream/sessions/alice-stream-000000
  # A first play here: the build is said, on the request and on the stream.
  [ "$(states | paste -sd" ")" = '["claimed","starting"] ["claimed","building n64/usa.zelda, a first play on this host"] ["playing",""] ["ended",""]' ]
  # And afterwards the registry can be told the pod has that build: hd, not the plain game.
  [ "$(cat "$T/shared/gotg-stream-host/games")" = "n64/usa.zelda.hd" ]
  # gotg play pushed its own saves on the way out.
  ! grep -q "^saves" "$GOTG_CALLS"
}

@test "a game killed with Wolf's group gets its saves pushed with the session's token, then the token goes" {
  STUB_REQUEST="$ZELDA" service
  SESSION_RUNS_PICKER=1 PLAY_SLEEP=300 setsid "$GOTG_STREAM_HOST_BIN" game 2>/dev/null &
  local pid=$!
  for _ in $(seq 100); do grep -q "^play" "$GOTG_CALLS" 2>/dev/null && break; sleep 0.1; done
  [ "$(head -1 "$T/shared/gotg-stream-host/busy.d/alice-stream-000000")" = "streaming n64/usa.zelda" ]
  kill -KILL -- "-$pid"
  wait_for DELETE /stream/sessions/alice-stream-000000
  grep -Eq '^saves saves push n64/usa.zelda hd config=\{"url":"http://127.0.0.1:[0-9]+","token":"gotg_session-token"\}$' "$GOTG_CALLS"
  [ "$(states | tail -1)" = '["ended","the stream closed"]' ]
  [ ! -e "$T/shared/gotg-stream-host/busy.d/alice-stream-000000" ]
  [ -z "$(find "$XDG_RUNTIME_DIR/gotg-stream-host" -name 'alice-stream-*')" ]
}

# node3: the registry dropped the host while this game streamed (busy over 64 characters).
HORSES=3ds/eur.2in1_horses_3d_vol_3_my_riding_stables_3d_jumping_for_the_team_and_my_western_horse_3d

@test "a game with a long id says what streams in busy text the registry takes" {
  STUB_REQUEST='{"id":"00000000000000aa","game":"'"$HORSES"'","state":"claimed"}' service
  SESSION_RUNS_PICKER=1 PLAY_SLEEP=300 setsid "$GOTG_STREAM_HOST_BIN" game 2>/dev/null &
  local pid=$!
  for _ in $(seq 100); do grep -q "^play" "$GOTG_CALLS" 2>/dev/null && break; sleep 0.1; done
  [ "$(head -1 "$T/shared/gotg-stream-host/busy.d/alice-stream-000000")" = "streaming 3ds/eur.2in1_horses_3d_vol_3_my_riding_stables_3d_jum…" ]
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for POST /stream/hosts
  [ "$(requests POST /stream/hosts | head -1 | jq -r '.body | fromjson | .busy | length')" -eq 64 ]
  ! grep -q "refused\|missed" "$T/beat.log"
  kill -KILL -- "-$pid"
  wait_for DELETE /stream/sessions/alice-stream-000000
}

@test "a heartbeat refused for its busy text is sent again without it, and the host stays listed" {
  service
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=60
  mkdir -p "$T/shared/gotg-stream-host/busy.d"
  printf 'streaming\t%s\n' "$HORSES" >"$T/shared/gotg-stream-host/busy.d/s1"
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  for _ in $(seq 50); do grep -q "^.*registered cluster" "$T/beat.log" && break; sleep 0.1; done
  [ "$(requests POST /stream/hosts | jq -c '.body | fromjson | has("busy")' | paste -sd" ")" = "true false" ]
  grep -q "the registry refused the heartbeat's busy text (streaming	3ds/eur.2in1_horses" "$T/beat.log"
  grep -q "registered cluster" "$T/beat.log"
  ! grep -q "missed a heartbeat" "$T/beat.log"
}

@test "busy text past 64 characters is cut before it is sent" {
  service
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=60
  mkdir -p "$T/shared/gotg-stream-host/busy.d"
  local line="closing $HORSES: saving"
  echo "$line" >"$T/shared/gotg-stream-host/busy.d/s1"
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for POST /stream/hosts
  [ "$(requests POST /stream/hosts | jq -r '.body | fromjson | .busy')" = "${line:0:64}" ]
  ! grep -q "refused" "$T/beat.log"
}

@test "the same game waits for the session before it to push its saves" {
  STUB_REQUEST="$ZELDA" service
  mkdir -p "$T/shared/gotg-stream-host/busy.d"
  printf 'closing n64/usa.zelda: saving\nn64/usa.zelda\n' >"$T/shared/gotg-stream-host/busy.d/alice-stream-0000ff"
  SESSION_RUNS_PICKER=1 PLAY_SLEEP=300 GOTG_STREAM_SAVES_POLL=0.1 setsid "$GOTG_STREAM_HOST_BIN" game 2>"$T/game.err" &
  local pid=$!
  until_true grep -q "waiting for the last n64/usa.zelda session to end and push its saves" "$T/game.err"
  ! grep -q "^play" "$GOTG_CALLS" 2>/dev/null
  rm "$T/shared/gotg-stream-host/busy.d/alice-stream-0000ff"
  for _ in $(seq 100); do grep -q "^play" "$GOTG_CALLS" 2>/dev/null && break; sleep 0.1; done
  grep -q "^play n64/usa.zelda" "$GOTG_CALLS"
  kill -KILL -- "-$pid"
  wait_for DELETE /stream/sessions/alice-stream-000000
  [ "$(states | head -1)" = '["claimed","waiting for the last n64/usa.zelda session'"'"'s saves"]' ]
}

# What node3's first DK64 play said before it failed.
dk64_build() {
  cat >"$T/build" <<'EOF'
building '/nix/store/0aj3ylq9xg3vhhxl7a5kmw8xj2q3v9wq-dk64_tag_anywhere.zip.drv'...
building '/nix/store/1ndh1f0bqw7ghm4j1y1m3jmz3fx6m5c4-sdl3-3.4.16.drv'...
building '/nix/store/2q7bb0hm9y0g6ff1pph2j1w1jk8d4vcz-sdl2-compat-2.32.72.drv'...
error: home directory "/homeless-shelter" exists; please remove it to assure purity of builds without sandboxing
error: could not build n64.usa.donkey_kong_64 from /nix/var/gotg/library, and it has never been built here
EOF
}

@test "a first play's builds are sandboxed, and a stray /homeless-shelter is removed first" {
  STUB_REQUEST="$ZELDA" service
  mkdir -p "$T/homeless/x"
  GOTG_HOMELESS="$T/homeless" SESSION_RUNS_PICKER=1 host game
  [ "$status" -eq 0 ]
  [ ! -e "$T/homeless" ]
  grep -q "a build left $T/homeless" <<<"$stderr"
  grep -qx "sandbox = true" "$GOTG_CALLS"
}

@test "a first play that cannot be built ends its request with the build's own error" {
  dk64_build
  STUB_REQUEST='{"id":"00000000000000aa","game":"n64/usa.donkey_kong_64","state":"claimed"}' service
  PLAY_BUILD="$T/build" PLAY_BUILD_FAILS=1 SESSION_RUNS_PICKER=1 host game
  wait_for DELETE /stream/sessions/
  [ "$(states | tail -1)" = \
    '["ended","cluster could not build n64/usa.donkey_kong_64: home directory \"/homeless-shelter\" exists; please remove it to assure purity of builds without sandboxing"]' ]
}

@test "a first play says which derivation it is building as it goes" {
  dk64_build
  STUB_REQUEST='{"id":"00000000000000aa","game":"n64/usa.donkey_kong_64","state":"claimed"}' service
  head -3 "$T/build" >"$T/build3"
  PLAY_BUILD="$T/build3" PLAY_BUILD_STEP=0.4 GOTG_STREAM_PROGRESS_EVERY=0.1 SESSION_RUNS_PICKER=1 host game
  wait_for DELETE /stream/sessions/
  states | grep '"building n64/usa.donkey_kong_64, a first play on this host: sdl3-3.4.16 (2 built or building)"' >/dev/null
  states | grep '"building n64/usa.donkey_kong_64, a first play on this host: sdl2-compat-2.32.72 (3 built or building)"' >/dev/null
  [ "$(states | tail -1)" = '["ended",""]' ]
}

@test "a game that fails ends its request with the reason" {
  STUB_REQUEST="$ZELDA" service
  SESSION_RUNS_PICKER=1 PLAY_EXIT=3 host game
  wait_for DELETE /stream/sessions/
  [ "$(states | tail -1)" = '["ended","the game exited with status 3"]' ]
}

@test "a game stopped from the menu gets its saves pushed with the session's token" {
  # Exit leaves a non-zero status; the kill switch's own push is no promise.
  STUB_REQUEST="$ZELDA" service
  SESSION_RUNS_PICKER=1 PLAY_EXIT=143 host game
  wait_for DELETE /stream/sessions/
  grep -Eq '^saves saves push n64/usa.zelda hd config=\{"url":"http://127.0.0.1:[0-9]+","token":"gotg_session-token"\}$' "$GOTG_CALLS"
  [ "$(states | tail -2 | paste -sd" ")" = '["playing","closing: the game exited, saving"] ["ended","the game exited with status 143"]' ]
}

@test "a request this host cannot start is refused with the reason, and no token is minted" {
  STUB_REQUEST='{"id":"00000000000000aa","game":"../../etc","state":"claimed"}' service
  host game
  [ "$status" -ne 0 ]
  [ "$(states)" = '["refused","not a game: ../../etc"]' ]
  [ -z "$(requests POST /stream/sessions)" ]
}

@test "a game whose session never started is refused, and the watcher pushes nothing" {
  STUB_REQUEST="$ZELDA" service
  GOTG_REFRESH_FAILS=1 host game
  [ "$status" -ne 0 ]
  [ "$(states)" = '["refused","no catalog could be fetched (see '"$GOTG_STREAM_HOME"'/.local/state/gotg/catalog-update.log)"]' ]
  wait_for DELETE /stream/sessions/alice-stream-000000
  ! grep -q "^saves" "$GOTG_CALLS"
  [ "$(states | wc -l)" -eq 1 ]
}

@test "the heartbeat says what this host streams while a game plays" {
  service
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2 GOTG_STREAM_PLATFORMS="n64  gamecube"
  mkdir -p "$T/shared/gotg-stream-host/busy.d"
  echo "streaming n64/usa.zelda" >"$T/shared/gotg-stream-host/busy.d/s1"
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>/dev/null &
  PIDS+=($!)
  wait_for POST /stream/hosts
  [ "$(requests POST /stream/hosts | head -1 | jq -c '.body | fromjson | [.platforms, .busy]')" = \
    '[["n64","gamecube"],"streaming n64/usa.zelda"]' ]
}

@test "a session's start and end are beaten at once, not a heartbeat later" {
  service
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=60 GOTG_STREAM_BUSY_POLL=0.1
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for POST /stream/hosts
  mkdir -p "$T/shared/gotg-stream-host/busy.d"
  echo "streaming n64/usa.zelda" >"$T/shared/gotg-stream-host/busy.d/s1"
  for _ in $(seq 30); do [ "$(requests POST /stream/hosts | wc -l)" -ge 2 ] && break; sleep 0.1; done
  rm "$T/shared/gotg-stream-host/busy.d/s1"
  for _ in $(seq 30); do [ "$(requests POST /stream/hosts | wc -l)" -ge 3 ] && break; sleep 0.1; done
  [ "$(requests POST /stream/hosts | jq -r '.body | fromjson | .busy' | paste -sd,)" = ",streaming n64/usa.zelda," ]
  # Nothing about a games list the wolf container has not written yet.
  [ ! -s "$T/beat.log" ] || ! grep -q "No such file" "$T/beat.log"
}

@test "the inbox's PIN pairs the Moonlight waiting on Wolf, and an install is refused" {
  echo '{"pair":[{"pin":"4321","client":"deck"}],"install":[{"id":"00000000000000bb"}]}' >"$T/inbox"
  STUB_INBOX="$T/inbox" service
  STUB_PENDING='[{"pair_secret":"abc123","client_ip":"192.168.0.40"}]' stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  export GOTG_STREAM_SLOT=6 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2
  stub serverinfo 53989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for POST /api/v1/pair/client
  [ "$(requests POST /api/v1/pair/client | jq -c '.body | fromjson')" = '{"pair_secret":"abc123","pin":"4321"}' ]
  [ "$(requests GET /stream/hosts/cluster/inbox | head -1 | jq -r .path)" = "/stream/hosts/cluster/inbox?wait=25" ]
  wait_for POST /stream/requests/00000000000000bb
  [ "$(requests POST /stream/requests/00000000000000bb | jq -c '.body | fromjson')" = \
    '{"state":"refused","reason":"cluster does not install games"}' ]
  ! grep -q 4321 "$T/beat.log"
}

# --- the GPU: /run/opengl-driver as node3's CDI mounts it, or built ----------

# nvidia_tree <dir>: the NVIDIA half of a NixOS node's /run/opengl-driver.
nvidia_tree() {
  mkdir -p "$1/lib/gbm" "$1/share/glvnd/egl_vendor.d" "$1/share/vulkan/icd.d" "$1/share/egl/egl_external_platform.d"
  touch "$1/lib/libEGL_nvidia.so.0" "$1/lib/libGLX_nvidia.so.0" "$1/lib/libnvidia-egl-wayland.so.1"
  touch "$1/lib/gbm/nvidia-drm_gbm.so"
  echo '{}' >"$1/share/glvnd/egl_vendor.d/10_nvidia.json"
  echo '{}' >"$1/share/glvnd/egl_vendor.d/50_mesa.json"
  echo '{}' >"$1/share/vulkan/icd.d/lvp_icd.x86_64.json"
  echo '{}' >"$1/share/egl/egl_external_platform.d/10_nvidia_wayland.json"
}

@test "gpu uses node3's read-only /run/opengl-driver as it is, and adds only the Vulkan ICD it lacks" {
  # On node3 CDI mounts the node's own tree there read-only; rm'ing in it
  # failed file by file and left the game no GPU.
  nvidia_tree "$T/ro"
  local before
  before="$(find "$T/ro" | sort)"
  chmod -R a-w "$T/ro"
  GOTG_OPENGL_DRIVER="$T/ro" host gpu
  chmod -R u+w "$T/ro"
  [ "$status" -eq 0 ]
  [ "$(find "$T/ro" | sort)" = "$before" ]
  [[ "$stderr" == *"$T/ro: the node's NVIDIA userspace, used as mounted"* ]]
  [[ "$stderr" == *"Vulkan ICD: $T/gpu/nvidia_icd.json"* ]]
  [ "$(jq -r .ICD.library_path "$T/gpu/nvidia_icd.json")" = "$T/ro/lib/libGLX_nvidia.so.0" ]
  grep -qx "VK_DRIVER_FILES=$T/gpu/nvidia_icd.json" "$T/gpu/env"
  ! grep -q "^LD_LIBRARY_PATH=" "$T/gpu/env"
}

@test "gpu says which Vulkan ICD a mounted tree has, and names NVIDIA's files alone, as mesa's dangle on node3" {
  nvidia_tree "$T/ro"
  local icd="$T/ro/share/vulkan/icd.d/nvidia_icd.x86_64.json"
  echo '{}' >"$icd"
  GOTG_OPENGL_DRIVER="$T/ro" host gpu
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Vulkan ICD: $icd"* ]]
  [ ! -e "$T/gpu/nvidia_icd.json" ]
  grep -qx "VK_DRIVER_FILES=$icd" "$T/gpu/env"
  grep -qx "VK_LOADER_LAYERS_DISABLE=\*MESA\*" "$T/gpu/env"
  grep -qx "__EGL_VENDOR_LIBRARY_FILENAMES=$T/ro/share/glvnd/egl_vendor.d/10_nvidia.json" "$T/gpu/env"
  grep -qx "__GLX_VENDOR_LIBRARY_NAME=nvidia" "$T/gpu/env"
}

@test "a driver library that needs what the pod lacks is copied to find the image's, and nothing is shadowed" {
  # node3: libGLX_nvidia's RUNPATH names the node's libX11 and libXext, which
  # CDI does not mount, so no Vulkan, EGL or GLX in anything not linking them.
  nvidia_tree "$T/ro"
  cp "$ORPHAN_LIB" "$T/ro/lib/libGLX_nvidia.so.580"
  ln -sf libGLX_nvidia.so.580 "$T/ro/lib/libGLX_nvidia.so.0"
  local before
  before="$(find "$T/ro" | sort)"
  chmod -R a-w "$T/ro"
  GOTG_OPENGL_DRIVER="$T/ro" host gpu
  chmod -R u+w "$T/ro"
  [ "$status" -eq 0 ]
  [ "$(find "$T/ro" | sort)" = "$before" ]
  local d="$T/gpu/driver"
  # One copy, named as the tree names it; the image's libraries only on its RUNPATH.
  [ "$(ls "$d" | paste -sd' ')" = "libGLX_nvidia.so.0 libGLX_nvidia.so.580" ]
  [ -L "$d/libGLX_nvidia.so.580" ] || [ -L "$d/libGLX_nvidia.so.0" ]
  grep -qx "LD_LIBRARY_PATH=$d" "$T/gpu/env"
  ldd "$d/libGLX_nvidia.so.0" | grep "libXext.so.6 => /nix/store/.*-nvidia-x11-deps/lib/libXext.so.6" >/dev/null
  [ "$(jq -r .ICD.library_path "$(sed -n 's/^VK_DRIVER_FILES=//p' "$T/gpu/env")")" = "$d/libGLX_nvidia.so.0" ]
  [[ "$stderr" == *"driver libraries copied to take the image's: libGLX_nvidia.so.0; unresolved: libnvidia-nowhere.so.1 (libGLX_nvidia.so.0)"* ]]
}

@test "Wolf gets the pod's PATH and none of what gpu writes for the game" {
  # node3, 0366609: with this script's tools first on PATH Wolf's EGL fell to
  # mesa and it could stream nothing, the picker app included.
  nvidia_tree "$T/ro"
  cp "$ORPHAN_LIB" "$T/ro/lib/libGLX_nvidia.so.0"
  printf '#!%s\nenv\n' "$BASH" >"$T/entrypoint"
  chmod +x "$T/entrypoint"
  echo '{}' >"$T/sysnames"
  WOLF_ENTRYPOINT="$T/entrypoint" GOTG_STREAM_INPUT_DIR="$T/input" GOTG_STREAM_NODES_ONCE=1 \
    GOTG_STREAM_SYSNAMES_FILE="$T/sysnames" GOTG_OPENGL_DRIVER="$T/ro" host wolf
  [ "$status" -eq 0 ]
  grep -q "^LD_LIBRARY_PATH=" "$T/gpu/env"
  grep -qxF "PATH=$PATH" <<<"$output"
  local key
  while IFS='=' read -r key _; do
    if grep -q "^$key=" <<<"$output"; then
      echo "Wolf has $key" >&2
      return 1
    fi
  done <"$T/gpu/env"
}

@test "with no tree mounted, gpu builds one of its own from the driver CDI mounted, and names it by env" {
  local root="$T/store/0123456789abcdfghijklmnpqrsvwxyz-nvidia-x11-580.196.07"
  mkdir -p "$root/lib"
  touch "$root/lib/libGLX_nvidia.so.0" "$root/lib/libEGL_nvidia.so.0" "$root/lib/libnvidia-allocator.so.1" \
    "$root/lib/libcuda.so.1"
  printf '1 0 0:1 / %s ro - ext4 /dev/x ro\n' "$root/lib/libGLX_nvidia.so.0" "$root/lib/libEGL_nvidia.so.0" >"$T/mountinfo"
  host gpu
  [ "$status" -eq 0 ]
  local d="$T/gpu/opengl-driver"
  [ "$(readlink "$d/lib/libcuda.so.1")" = "$root/lib/libcuda.so.1" ]
  [ "$(readlink "$d/lib/gbm/nvidia-drm_gbm.so")" = "$d/lib/libnvidia-allocator.so.1" ]
  [ -e "$d/lib/libnvidia-egl-wayland.so.1" ] && [ -e "$d/lib/libnvidia-egl-gbm.so.1" ]
  [ "$(jq -r .ICD.library_path "$d/share/glvnd/egl_vendor.d/10_nvidia.json")" = "$d/lib/libEGL_nvidia.so.0" ]
  [ "$(jq -r .ICD.library_path "$T/gpu/nvidia_icd.json")" = "$d/lib/libGLX_nvidia.so.0" ]
  [ "$(jq -r .ICD.library_path "$T/gpu/egl_external_platform.d/10_nvidia_wayland.json")" = \
    "$d/lib/libnvidia-egl-wayland.so.1" ]
  grep -qx "LD_LIBRARY_PATH=$d/lib" "$T/gpu/env"
  grep -qx "__EGL_VENDOR_LIBRARY_FILENAMES=$d/share/glvnd/egl_vendor.d/10_nvidia.json" "$T/gpu/env"
  grep -qx "GBM_BACKENDS_PATH=$d/lib/gbm" "$T/gpu/env"
  grep -qx "__EGL_EXTERNAL_PLATFORM_CONFIG_DIRS=$T/gpu/egl_external_platform.d" "$T/gpu/env"
}

@test "gpu with no NVIDIA userspace anywhere builds nothing, and Wolf still starts" {
  host gpu
  [ "$status" -eq 0 ] && [ ! -e "$T/gpu/opengl-driver" ] && [ ! -s "$T/gpu/env" ]
}

@test "the game's gamescope gets what gpu wrote, and nothing that is not a variable" {
  STUB_REQUEST="$ZELDA" service
  mkdir -p "$T/gpu"
  printf 'VK_DRIVER_FILES=%s\nnot a line\n' "$T/gpu/nvidia_icd.json" >"$T/gpu/env"
  SESSION_RUNS_PICKER=1 host game
  [ "$status" -eq 0 ]
  grep -qx "VK_DRIVER_FILES=$T/gpu/nvidia_icd.json" "$GAMESCOPE_OUT"
}

# --- a session its client left -------------------------------------------------

@test "a session whose client left is ended after the grace, not kept for good" {
  printf 'event: wolf::core::events::PauseStreamEvent\ndata: {"session_id":18446744073709551557}\n\n' >"$T/events"
  STUB_EVENTS="$T/events" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  GOTG_STREAM_END_AFTER=0.3 GOTG_STREAM_INPUT_DIR="$T/input" "$GOTG_STREAM_HOST_BIN" inputs 2>"$T/inputs.log" &
  PIDS+=($!)
  wait_for POST /api/v1/sessions/stop
  [ "$(requests POST /api/v1/sessions/stop | head -1 | jq -r .body)" = '{"session_id":"18446744073709551557"}' ]
  grep -q "session 18446744073709551557: its client left; ending it in 0.3s" "$T/inputs.log"
}

@test "a client that comes back within the grace keeps its session" {
  printf 'event: wolf::core::events::PauseStreamEvent\ndata: {"session_id":8}\n\nevent: wolf::core::events::ResumeStreamEvent\ndata: {"session_id":8}\n\n' \
    >"$T/events"
  STUB_EVENTS="$T/events" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  # A grace the Resume cannot miss; 0.5 s raced it.
  GOTG_STREAM_END_AFTER=3 GOTG_STREAM_INPUT_DIR="$T/input" "$GOTG_STREAM_HOST_BIN" inputs 2>"$T/inputs.log" &
  PIDS+=($!)
  for _ in $(seq 50); do grep -q "session 8: its client came back" "$T/inputs.log" && break; sleep 0.1; done
  grep -q "session 8: its client came back" "$T/inputs.log"
  sleep 3.5 # lint: sleep-ok past the 3 s grace, no stop may have gone out
  [ -z "$(requests POST /api/v1/sessions/stop)" ]
}

# clientless <wolf sessions>: a game streaming, Wolf's session 8 paused (its client left), and the beat.
clientless() {
  service
  printf 'event: wolf::core::events::PauseStreamEvent\ndata: {"session_id":8}\n\n' >"$T/events"
  STUB_EVENTS="$T/events" STUB_WOLF_SESSIONS="$1" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  mkdir -p "$T/shared/gotg-stream-host/busy.d"
  printf 'streaming n64/usa.zelda\nn64/usa.zelda\n' >"$T/shared/gotg-stream-host/busy.d/alice-stream-000000"
  GOTG_STREAM_END_AFTER=60 GOTG_STREAM_INPUT_DIR="$T/input" "$GOTG_STREAM_HOST_BIN" inputs 2>/dev/null &
  PIDS+=($!)
  export GOTG_STREAM_SLOT=5 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=60 GOTG_STREAM_BUSY_POLL=0.1
  stub serverinfo 52989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  # Once the pause is heard, the next beat says what it made of it.
  for _ in $(seq 50); do [ -e "$T/shared/gotg-stream-host/clientless/8" ] && break; sleep 0.1; done
  local n
  n="$(requests POST /stream/hosts | wc -l)"
  for _ in $(seq 30); do (($(requests POST /stream/hosts | wc -l) > n)) && break; sleep 0.1; done
}

@test "a game whose client left does not make the host busy to its owner during the grace" {
  # node3: the owner's next game was refused "cluster is busy" for the 30 s grace.
  clientless '[{"client_id":"8","client_ip":"127.0.0.1","app_id":"2"}]'
  [ -e "$T/shared/gotg-stream-host/clientless/8" ]
  [ "$(requests POST /stream/hosts | tail -1 | jq -r '.body | fromjson | .busy')" = "" ]
}

@test "the host stays busy while another session still has its client" {
  clientless '[{"client_id":"8","client_ip":"127.0.0.1","app_id":"2"},{"client_id":"9","client_ip":"192.168.0.50","app_id":"2"}]'
  [ "$(requests POST /stream/hosts | jq -r '.body | fromjson | .busy' | sort -u)" = "streaming n64/usa.zelda" ]
}

@test "a client that comes back takes the session off the clientless list" {
  printf 'event: wolf::core::events::PauseStreamEvent\ndata: {"session_id":8}\n\nevent: wolf::core::events::ResumeStreamEvent\ndata: {"session_id":8}\n\n' \
    >"$T/events"
  STUB_EVENTS="$T/events" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  GOTG_STREAM_END_AFTER=60 GOTG_STREAM_INPUT_DIR="$T/input" "$GOTG_STREAM_HOST_BIN" inputs 2>"$T/inputs.log" &
  PIDS+=($!)
  for _ in $(seq 30); do grep -q "came back" "$T/inputs.log" && break; sleep 0.1; done
  [ -d "$T/shared/gotg-stream-host/clientless" ] && [ ! -e "$T/shared/gotg-stream-host/clientless/8" ]
}

@test "a rolled pod is registered as soon as Wolf answers, not a heartbeat later" {
  service
  export GOTG_STREAM_SLOT=7 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=60 GOTG_STREAM_READY_POLL=0.2
  "$GOTG_STREAM_HOST_BIN" beat 2>/dev/null &
  PIDS+=($!)
  sleep 0.5 # lint: sleep-ok Wolf comes up after the beat has started
  stub serverinfo 54989
  wait_for POST /stream/hosts
}

@test "a game this pod has built plays at once, with nothing on the stream before it" {
  STUB_REQUEST="$ZELDA" service
  mkdir -p "$GOTG_STREAM_HOME/.local/state/gotg/games/n64.usa.zelda.hd/bin"
  SESSION_RUNS_PICKER=1 PLAY_SLEEP=2 host game
  wait_for DELETE /stream/sessions/
  [ "$(states | paste -sd" ")" = '["claimed","starting"] ["playing",""] ["ended",""]' ]
}

@test "a stream closed under a game says it is closing while its saves are pushed" {
  STUB_REQUEST="$ZELDA" service
  SESSION_RUNS_PICKER=1 PLAY_SLEEP=300 setsid "$GOTG_STREAM_HOST_BIN" game 2>/dev/null &
  local pid=$!
  for _ in $(seq 100); do grep -q "^play" "$GOTG_CALLS" 2>/dev/null && break; sleep 0.1; done
  kill -KILL -- "-$pid"
  wait_for DELETE /stream/sessions/alice-stream-000000
  [ "$(states | tail -2 | paste -sd" ")" = '["playing","closing: the stream closed, saving"] ["ended","the stream closed"]' ]
}

@test "the pod's built games reach the registry when its copy is stale, and not every beat" {
  # The chooser read "not installed on cluster" for the game the pod had just played.
  mkdir -p "$GOTG_STREAM_HOME/.local/state/gotg/games/"{3ds.eur.horses_3d.bin,n64.usa.zelda.hd,n64.usa.dk64,junk}
  mkdir -p "$GOTG_STREAM_HOME/.local/state/gotg/games/"{n64.usa.zelda.hd,n64.usa.dk64}/bin
  "$GOTG_STREAM_HOST_BIN" games-list
  [ "$(cat "$T/shared/gotg-stream-host/games")" = "n64/usa.dk64
n64/usa.zelda.hd" ]
  STUB_GAMES=stale service
  export GOTG_STREAM_SLOT=8 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2
  stub serverinfo 55989
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  wait_for PUT /stream/hosts/cluster/games
  [ "$(requests PUT /stream/hosts/cluster/games | head -1 | jq -c '.body | fromjson')" = '{"games":["n64/usa.dk64","n64/usa.zelda.hd"]}' ]
  sleep 1 # lint: sleep-ok an unchanged list must not be sent again; this is how long it is given
  [ "$(requests PUT /stream/hosts/cluster/games | wc -l)" -eq 1 ]
  [ "$(requests POST /stream/hosts | head -1 | jq -r '.body | fromjson | .games_hash')" = \
    "$(printf 'n64/usa.dk64\nn64/usa.zelda.hd\n' | sha256sum | cut -d' ' -f1)" ]
}

@test "the witness says which of the session's programs draw on NVIDIA and which in software" {
  local p="$T/fakeproc"
  mkdir -p "$p/100" "$p/101" "$p/102"
  echo '100 (bash) S 1 100 77 0' >"$p/100/stat"
  echo '101 (azahar (qt)) S 100 100 77 0' >"$p/101/stat"
  echo '102 (gamescope-wl) S 100 100 77 0' >"$p/102/stat"
  echo azahar >"$p/101/comm"
  echo gamescope-wl >"$p/102/comm"
  echo '7f00 r-xp /run/opengl-driver/lib/libnvidia-glcore.so.580.196.07' >"$p/101/maps"
  mkdir -p "$p/101/fd" && ln -s /dev/nvidia0 "$p/101/fd/7"
  echo '7f00 r-xp /nix/store/x-mesa/lib/libgallium-25.so' >"$p/102/maps"
  GOTG_STREAM_PROC="$p" GOTG_STREAM_WITNESS_SELF=100 GOTG_STREAM_WITNESS_ROUNDS=1 GOTG_STREAM_WITNESS_EVERY=0 host gpu-witness
  [[ "$stderr" == *"GPU: azahar (pid 101) has NVIDIA's GL and the GPU open (libnvidia-glcore.so.580.196.07)"* ]]
  [[ "$stderr" == *"GPU: gamescope-wl (pid 102) draws in software (libgallium-25.so)"* ]]
}

@test "NVIDIA's EGL is shown the tree's platforms, by absolute path, so Xwayland's glamor can use GBM" {
  # On node3 gamescope's Xwayland logged "glamor: failed to setup GBM backend" and
  # never mapped libnvidia-egl-gbm: NVIDIA's EGL looks for platforms in /etc and
  # /usr/share, which NixOS links to the tree and the pod does not.
  nvidia_tree "$T/ro"
  rm "$T/ro/share/egl/egl_external_platform.d/10_nvidia_wayland.json"
  touch "$T/ro/lib/libnvidia-egl-gbm.so.1"
  echo '{"ICD":{"library_path":"libnvidia-egl-gbm.so.1"}}' >"$T/ro/share/egl/egl_external_platform.d/84_nvidia_gbm.json"
  echo '{"ICD":{"library_path":"libnvidia-egl-wayland.so.1"}}' >"$T/ro/share/egl/egl_external_platform.d/89_nvidia_wayland.json"
  echo '{"ICD":{"library_path":"libnvidia-egl-foo.so.1"}}' >"$T/ro/share/egl/egl_external_platform.d/79_nvidia_foo.json"
  GOTG_OPENGL_DRIVER="$T/ro" host gpu
  [ "$status" -eq 0 ]
  local d="$T/gpu/egl_external_platform.d"
  grep -qx "GBM_BACKENDS_PATH=$T/ro/lib/gbm" "$T/gpu/env"
  grep -qx "__EGL_VENDOR_LIBRARY_FILENAMES=$T/ro/share/glvnd/egl_vendor.d/10_nvidia.json" "$T/gpu/env"
  grep -qx "__EGL_EXTERNAL_PLATFORM_CONFIG_DIRS=$d" "$T/gpu/env"
  [ "$(jq -r .ICD.library_path "$d/84_nvidia_gbm.json")" = "$T/ro/lib/libnvidia-egl-gbm.so.1" ]
  [ "$(jq -r .ICD.library_path "$d/89_nvidia_wayland.json")" = "$T/ro/lib/libnvidia-egl-wayland.so.1" ]
  # Nothing of the tree's left out, and nothing named twice.
  [ "$(ls "$d" | paste -sd' ')" = "20_nvidia_xcb.json 20_nvidia_xlib.json 84_nvidia_gbm.json 89_nvidia_wayland.json" ]
  grep -qx "GOTG_AZAHAR_RENDERER=vulkan" "$T/gpu/env"
  [[ "$stderr" == *"EGL platform library libnvidia-egl-foo.so.1 is nowhere here"* ]]
}

@test "gpu says when GBM cannot work: no render node, or nvidia_drm without modeset" {
  nvidia_tree "$T/ro"
  mkdir -p "$T/dev/dri" "$T/sys/module/nvidia_drm/parameters"
  touch "$T/dev/dri/renderD128"
  echo N >"$T/sys/module/nvidia_drm/parameters/modeset"
  GOTG_STREAM_DEV="$T/dev" GOTG_OPENGL_DRIVER="$T/ro" host gpu
  [[ "$stderr" == *"DRM: render nodes $T/dev/dri/renderD128; nvidia_drm modeset=N"* ]]
  [[ "$stderr" == *"Xwayland will have no glamor, so no GLX"* ]]
  echo Y >"$T/sys/module/nvidia_drm/parameters/modeset"
  GOTG_STREAM_DEV="$T/dev" GOTG_OPENGL_DRIVER="$T/ro" host gpu
  [[ "$stderr" != *"no glamor"* ]]
}

@test "the witness tells NVIDIA's GL merely loaded from a context on the GPU" {
  local p="$T/fakeproc"
  mkdir -p "$p/100" "$p/103/fd"
  echo '100 (bash) S 1 100 77 0' >"$p/100/stat"
  echo '103 (.azahar-wrapped) S 100 100 77 0' >"$p/103/stat"
  echo .azahar-wrapped >"$p/103/comm"
  echo '7f00 r-xp /run/opengl-driver/lib/libEGL_nvidia.so.0' >"$p/103/maps"
  GOTG_STREAM_PROC="$p" GOTG_STREAM_WITNESS_SELF=100 GOTG_STREAM_WITNESS_ROUNDS=1 GOTG_STREAM_WITNESS_EVERY=0 host gpu-witness
  [[ "$stderr" == *"GPU: .azahar-wrapped (pid 103) has NVIDIA's GL loaded but no GPU open, so no context (libEGL_nvidia.so.0)"* ]]
}

@test "a game's session says what GLX its X11 has, or that it has none" {
  STUB_REQUEST="$ZELDA" service
  SESSION_RUNS_PICKER=1 PLAY_SLEEP=1 host game
  [[ "$stderr" == *"GLX: no X display in this session"* ]]
}

@test "an X11 with no GPU says so for GLX, EGL and Vulkan, and so does gamescope's Wayland" {
  STUB_REQUEST="$ZELDA" service
  GAMESCOPE_DISPLAY=:97 SESSION_RUNS_PICKER=1 PLAY_SLEEP=4 host game
  [[ "$stderr" == *"GLX on :97: none (Error: unable to open display :97)"* ]]
  [[ "$stderr" != *"mesa in software"* ]]
  [[ "$stderr" == *"EGL on :97: none ("* ]]
  [[ "$stderr" == *"Vulkan on :97: none ("* ]]
  [[ "$stderr" == *"Vulkan on gamescope-0: none ("* ]]
}
