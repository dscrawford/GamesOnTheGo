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
  export XDG_RUNTIME_DIR="$T/run"
  mkdir -p "$XDG_RUNTIME_DIR"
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

service() {
  SERVICE_PORT=$((20000 + RANDOM % 9000))
  export GOTG_SERVICE_URL="http://127.0.0.1:$SERVICE_PORT"
  stub service "$SERVICE_PORT"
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

@test "a session's token is revoked once it ends, even killed with its group" {
  service
  SESSION_SLEEP=300 setsid "$GOTG_STREAM_HOST_BIN" session &
  local pid=$!
  sleep 1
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
(app,) = profile["apps"]
assert app["title"] == "GOTG" and app["start_virtual_compositor"] and app["start_audio_server"]
assert app["runner"] == {"type": "process", "run_cmd": "/nix/var/gotg/hosts/alice/bin/gotg-stream-host session"}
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
  sleep 1
  [ -z "$(requests POST /stream/hosts)" ]
  stub serverinfo 50989
  wait_for POST /stream/hosts
  [ "$(requests POST /stream/hosts | head -1 | jq -c '.body | fromjson')" = \
    '{"name":"cluster","backend":"wolf","address":"192.168.0.6","port":50989,"gpu":"GTX 1080 Ti","capacity":2}' ]
  [ "$(requests POST /stream/hosts | head -1 | jq -r .auth)" = "Bearer gotg_host-token" ]
}

@test "the heartbeat says once that it registered, after saying Wolf was not up yet" {
  service
  export GOTG_STREAM_SLOT=2 GOTG_STREAM_ADDRESS=192.168.0.6 GOTG_STREAM_HEARTBEAT=0.2
  "$GOTG_STREAM_HOST_BIN" beat 2>"$T/beat.log" &
  PIDS+=($!)
  sleep 0.5
  stub serverinfo 49989
  wait_for POST /stream/hosts
  sleep 1
  [ "$(requests POST /stream/hosts | wc -l)" -gt 2 ]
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
  sleep 0.5
  grep -q "POST /stream/hosts: 403 refused" "$T/beat.log"
  ! grep -q "registered" "$T/beat.log"
}

@test "a pod's /dev/input gets exactly its Wolf's pads, and loses them on unplug" {
  local dir="$T/input" events="$T/events"
  mkdir -p "$dir"
  touch "$dir/event3" # left from before a restart
  cat >"$events" <<'EOF'
event: wolf::core::events::PlugDeviceEvent
data: {"session_id":"1","udev_events":[{"ACTION":"add","DEVNAME":"/dev/input/event21","MAJOR":"13","MINOR":"85"},{"ACTION":"add","DEVNAME":"/dev/input/js4","MAJOR":"13","MINOR":"4"},{"ACTION":"add","DEVNAME":"/dev/hidraw2","MAJOR":"244","MINOR":"2"},{"ACTION":"add","DEVNAME":"/dev/input/../../etc/x","MAJOR":"1","MINOR":"1"}],"udev_hw_db_entries":[]}

event: wolf::core::events::StreamSession
data: {}

event: wolf::core::events::UnplugDeviceEvent
data: {"session_id":"1","udev_events":[{"ACTION":"remove","DEVNAME":"/dev/input/js4","MAJOR":"13","MINOR":"4"}],"udev_hw_db_entries":[]}

EOF
  # A plain file in place of a device: a build sandbox may not mknod.
  cat >"$T/mknod" <<EOF
#!$BASH
echo "\$5 \$6" >"\$3"
EOF
  chmod +x "$T/mknod"
  STUB_EVENTS="$events" stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  GOTG_STREAM_INPUT_DIR="$dir" GOTG_STREAM_MKNOD="$T/mknod" "$GOTG_STREAM_HOST_BIN" inputs 2>/dev/null &
  PIDS+=($!)
  sleep 2
  [ "$(ls "$dir")" = "event21" ]
  [ "$(cat "$dir/event21")" = "13 85" ]
}

@test "pairing completes the one Moonlight waiting, with its PIN" {
  STUB_PENDING='[{"pair_secret":"abc123","client_ip":"192.168.0.40"}]' stub wolf "$XDG_RUNTIME_DIR/wolf.sock"
  host pair 1234
  [ "$status" -eq 0 ]
  [ "$(requests POST /api/v1/pair/client | jq -c '.body | fromjson')" = '{"pair_secret":"abc123","pin":"1234"}' ]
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
