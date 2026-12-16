#!/usr/bin/env bats
# `gotg stream`: a machine registers itself as a Moonlight host, and lists what it can reach.

bats_require_minimum_version 1.5.0

load helper

setup() {
  setup_env
  start_saves_service
  # A person's own token, and the owner's stream grant for that person.
  local code
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite dan-pc 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  export DAN_TOKEN
  DAN_TOKEN="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
  write_api_config "$DAN_TOKEN"
  admin stream grant dan
  # Recorders for every tool `stream host` would really run.
  export GOTG_SYSTEMCTL="$TEST_TMP/systemctl" GOTG_IP="$TEST_TMP/ip" GOTG_LSPCI="$TEST_TMP/lspci"
  printf '#!/bin/sh\necho "$*" >>"%s/systemctl.log"\n' "$TEST_TMP" >"$GOTG_SYSTEMCTL"
  printf '#!/bin/sh\necho "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.42 uid 1000"\n' >"$GOTG_IP"
  printf '#!/bin/sh\necho "01:00.0 VGA compatible controller: NVIDIA Corporation AD103 [GeForce RTX 4080]"\n' >"$GOTG_LSPCI"
  chmod +x "$GOTG_SYSTEMCTL" "$GOTG_IP" "$GOTG_LSPCI"
  export GOTG_STREAM_SESSION="/nix/store/fake-stream-session/bin/gotg-stream-session"
}

teardown() { stop_saves_service; }

admin() {
  GOTG_ADMIN_TOKEN="admin-token" "$GOTG_BIN" admin "$@"
}

hosts_json() {
  curl -fsS -H "Authorization: Bearer ${1:-$DAN_TOKEN}" "$GOTG_SERVICE_URL/stream/hosts"
}

@test "stream host registers this machine with what it found, and starts both units" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  run hosts_json
  [ "$(jq -r '.hosts[0] | "\(.name) \(.backend) \(.address) \(.port) \(.capacity)"' <<<"$output")" = \
    "desk sunshine 192.168.0.42 47989 1" ]
  [[ "$(jq -r '.hosts[0].gpu' <<<"$output")" == "NVIDIA Corporation AD103"* ]]
  grep -q "enable --now gotg-stream-backend.service gotg-stream-heartbeat.service" "$TEST_TMP/systemctl.log"
  grep -q "ExecStart=.* stream beat --loop" "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
}

@test "the sunshine app GOTG runs the session launcher and leaves other apps alone" {
  mkdir -p "$XDG_CONFIG_HOME/sunshine"
  echo '{"env": {}, "apps": [{"name": "Desktop"}, {"name": "GOTG", "cmd": "old"}]}' \
    >"$XDG_CONFIG_HOME/sunshine/apps.json"
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  run jq -c '[.apps[] | [.name, .cmd]]' "$XDG_CONFIG_HOME/sunshine/apps.json"
  [ "$output" = '[["Desktop",null],["GOTG","/nix/store/fake-stream-session/bin/gotg-stream-session"]]' ]
}

@test "wolf gets the GOTG app once, as a process runner" {
  gotg stream host --backend wolf --name desk --capacity 3
  gotg stream host --backend wolf --name desk --capacity 3
  [ "$status" -eq 0 ]
  [ "$(grep -c '^title = "GOTG"$' "$XDG_CONFIG_HOME/wolf/config.toml")" -eq 1 ]
  grep -q 'run_cmd = "/nix/store/fake-stream-session/bin/gotg-stream-session"' "$XDG_CONFIG_HOME/wolf/config.toml"
  [ "$(hosts_json | jq -r '.hosts[0].capacity')" = 3 ]
}

@test "a field the service refuses stops stream host before any unit starts" {
  gotg stream host --name desk --capacity 0
  [ "$status" -ne 0 ]
  [[ "$stderr" == *capacity* ]]
  [ ! -e "$TEST_TMP/systemctl.log" ]
}

@test "stream hosts lists your hosts and the shared ones" {
  curl -fsS -X POST -H "Authorization: Bearer stream-token" "$GOTG_SERVICE_URL/stream/hosts" \
    -d '{"name": "gpu-node", "backend": "wolf", "address": "node3.lan", "port": 47989, "gpu": "", "capacity": 4}'
  gotg stream host --name desk --gpu ""
  gotg stream hosts
  [ "$status" -eq 0 ]
  [ "$(cut -f1-5 <<<"$output")" = "$(printf 'desk\tsunshine\t192.168.0.42:47989\tyours\t1 session\ngpu-node\twolf\tnode3.lan:47989\tshared\t4 sessions')" ]
  gotg stream hosts --json
  [ "$(jq -r .heartbeat <<<"$output")" = 60 ]
}

@test "stream hosts with nothing registered says how to add one" {
  gotg stream hosts
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"gotg stream host"* ]]
}

@test "stream stop takes the host off the list" {
  gotg stream host --name desk
  gotg stream stop
  [ "$status" -eq 0 ]
  grep -q "disable --now" "$TEST_TMP/systemctl.log"
  [ "$(hosts_json | jq '.hosts | length')" = 0 ]
}

@test "beat without a configured host says so" {
  gotg stream beat
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"gotg stream host"* ]]
}

@test "stream without a service configured points at login" {
  rm "$GOTG_CONFIG_DIR/api.json"
  gotg stream hosts
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"gotg login"* ]]
}

@test "without the stream grant, stream host says who can give it and starts nothing" {
  admin stream revoke dan
  gotg stream host --name desk
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"gotg admin stream grant dan"* ]]
  [ ! -e "$TEST_TMP/systemctl.log" ]
}

@test "admin stream grants, lists and revokes, and says when nothing changed" {
  run --separate-stderr admin stream list
  [ "$status" -eq 0 ]
  [ "$(tail -n +2 <<<"$output" | awk '{print $1}')" = dan ]
  run --separate-stderr admin stream grant dan
  [[ "$stderr" == *"already held"* ]]
  run --separate-stderr admin stream revoke dan
  [[ "$stderr" == *"no longer streams"* ]]
  run --separate-stderr admin stream list
  [ "$(tail -n +2 <<<"$output")" = "" ]
  run --separate-stderr admin stream grant legacy
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"not a usable user name"* ]]
}
