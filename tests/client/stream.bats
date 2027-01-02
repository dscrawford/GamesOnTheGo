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
  fake_library
  export GOTG_SWAYMSG="$TEST_TMP/no-swaymsg" GOTG_UHID="$TEST_TMP/uhid" GOTG_PACTL="$TEST_TMP/no-pactl"
  export GOTG_TAILSCALE="$TEST_TMP/no-tailscale"
  unset XDG_CURRENT_DESKTOP SWAYSOCK
}

# Tailscale up here, as 100.122.87.62.
tailnet_up() {
  make_stub "$GOTG_TAILSCALE" '[ "$*" = "ip -4" ] && echo 100.122.87.62'
}

# The library's stream backends, as a nix that records the build and links a
# tree of recorders where the root goes.
fake_library() {
  export GOTG_LIBRARY="$TEST_TMP/library-flake" GOTG_NIX="$TEST_TMP/bin/nix" BACKEND="$TEST_TMP/backend"
  export BRIDGE="$TEST_TMP/bridge"
  mkdir -p "$GOTG_LIBRARY" "$BACKEND/bin"
  # --dry-run answers as Nix does: Sunshine among what it would build when
  # NVENC_UNCACHED is set (the desktop, with only cache.nixos.org).
  make_stub "$GOTG_NIX" 'echo "$*" >>"'"$TEST_TMP"'/nix.log"' \
    'case "$*" in *--dry-run*)' \
    '  echo "these 2 derivations will be built:" >&2' \
    '  [ -z "${NVENC_UNCACHED:-}" ] || echo "  /nix/store/aaaa-sunshine-2026.914.233613.drv" >&2' \
    '  echo "  /nix/store/bbbb-gotg-stream-backend-2026.914.233613.drv" >&2' \
    '  [ -z "${NVENC_UNCACHED:-}" ] || echo "these 129 paths will be fetched (973.6 MiB download, 3.9 GiB unpacked):" >&2' \
    '  exit 0 ;; esac' \
    'to="'"$BACKEND"'"; case "$*" in *#gotg-stream-bridge*) to="'"$BRIDGE"'" ;; esac' \
    '[ "$to" != "'"$BRIDGE"'" ] || [ -z "${OLD_LIBRARY:-}" ] || {' \
    '  echo "error: flake does not provide attribute packages.x86_64-linux.gotg-stream-bridge" >&2; exit 1; }' \
    'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "$to" "$2"; shift; done'
  # No GPU but what a test gives it.
  export GOTG_SYS="$TEST_TMP/sys" GOTG_PROC="$TEST_TMP/proc"
  make_stub "$BACKEND/bin/sunshine" 'echo "$CONFIGURATION_DIRECTORY $*" >>"'"$TEST_TMP"'/sunshine.log"'
  make_stub "$BACKEND/bin/gotg-stream-session" 'true'
  make_stub "$BACKEND/bin/openssl" 'echo PUBKEY'
  make_stub "$BACKEND/bin/gamescope" 'true'
  make_stub "$BACKEND/bin/pactl" 'true'
  fake_bridge
}

# gotg-stream-bridge: paired once $TEST_TMP/bridge-paired exists, down while
# bridge-down does. `pair --json` puts its own pairing among Sunshine's pending
# ones, says PIN 5172, and is paired once the fake Sunshine is given it.
fake_bridge() {
  export GOTG_STREAM_BRIDGE_WAIT=2
  : >"$TEST_TMP/bridge-paired"
  make_stub "$BRIDGE/bin/gotg-stream-bridge" 't="'"$TEST_TMP"'"; echo "$*" >>"$t/bridge.log"' \
    '[ ! -e "$t/bridge-down" ] || { echo "{\"paired\": false, \"error\": \"not running\"}"; exit 3; }' \
    '[ ! -e "$t/bridge-old" ] || [ "$1" != paired ] || { echo "error: invalid choice: paired" >&2; exit 2; }' \
    'case "$1" in' \
    '  paired) [ -e "$t/bridge-paired" ] && exit 0; exit 1 ;;' \
    '  pair) [ ! -e "$t/bridge-paired" ] || { echo "{\"paired\": true, \"already\": true}"; exit 0; }' \
    '    p="{\"id\": \"b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0\", \"name\": \"roth\"}"' \
    '    [ -z "${STRANGER:-}" ] || p="{\"id\": \"0123456789abcdef0123456789abcdef\", \"name\": \"steamdeck\"}, $p"' \
    '    echo "{\"pairings\": [$p]}" >"$t/bridge-pending"' \
    '    echo "{\"pin\": \"5172\"}"' \
    '    for _ in $(seq 50); do [ -e "$t/bridge-entered" ] && break; sleep 0.1; done' \
    '    rm -f "$t/bridge-pending"' \
    '    [ -e "$t/bridge-entered" ] || { echo "{\"paired\": false, \"error\": \"PinWrong\"}"; exit 1; }' \
    '    : >"$t/bridge-paired"; echo "{\"paired\": true}" ;;' \
    'esac'
}

# A bridge that has never paired, with GOTG's Sunshine answering its API.
unpaired_bridge() {
  fake_sunshine_api
  rm -f "$TEST_TMP/bridge-paired"
}

sunshine_dir() { printf '%s/stream/sunshine' "$GOTG_CONFIG_DIR"; }

# GOTG's Sunshine answering its API: GET /api/pin lists $PENDING, POST pairs
# when the PIN is 1234; every request is logged with its body.
fake_sunshine_api() {
  export GOTG_SUNSHINE_CURL="$TEST_TMP/sunshine-curl"
  make_stub "$GOTG_SUNSHINE_CURL" \
    'cfg="$(cat)"; body=""; method=GET; url=""' \
    'while [ $# -gt 0 ]; do case "$1" in -X) method="$2"; shift ;; --data-binary) body="$2"; shift ;; https://*) url="$1" ;; esac; shift; done' \
    'echo "$method $url $body $cfg" >>"'"$TEST_TMP"'/api.log"' \
    'case "$method $url" in' \
    '  "GET "*/api/pin) if [ -e "'"$TEST_TMP"'/bridge-pending" ]; then cat "'"$TEST_TMP"'/bridge-pending"; else printf "%s" "${PENDING:-{\"pairings\": []\}}"; fi ;;' \
    '  "POST "*/api/pin) case "$body" in' \
    '      *\"1234\"*) echo "{\"status\": true}" ;;' \
    '      *b0b0b0b0*\"5172\"*) if [ -e "'"$TEST_TMP"'/sunshine-stale" ]; then echo "{\"status\": false}"; else : >"'"$TEST_TMP"'/bridge-entered"; echo "{\"status\": true}"; fi ;;' \
    '      *) echo "{\"status\": false}" ;; esac ;;' \
    '  "GET "*/api/clients/list) echo "{\"named_certs\": [{\"name\": \"steamdeck\", \"uuid\": \"u1\"}]}" ;;' \
    '  "POST "*/api/apps/close) [ -z "${SESSION_PID:-}" ] || kill "$SESSION_PID"; echo "{\"status\": true}" ;;' \
    'esac'
  mkdir -p "$(sunshine_dir)/credentials"
  echo cert >"$(sunshine_dir)/credentials/cert.pem"
}

teardown() {
  # A Plasma test's virtual-output holder, if it failed before letting go.
  kill "$(cat "$GOTG_STATE_DIR/stream-kwin-output.pid" 2>/dev/null)" 2>/dev/null || true
  # A stand-in kill switch left by a failed close holds bats' output open, and the run hangs.
  [[ -z "${KS_REAL:-}" ]] || kill "$KS_REAL" 2>/dev/null || true
  stop_saves_service
}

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

@test "the backend is the library's NVENC Sunshine, kept as a root, run with the desktop session" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  grep -q "build $GOTG_LIBRARY#stream-backend-nvidia -o $GOTG_STATE_DIR/stream --max-jobs 2 --cores 4" "$TEST_TMP/nix.log"
  [ "$(readlink "$GOTG_STATE_DIR/stream")" = "$BACKEND" ]
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-backend.service"
  grep -q '^ExecStart=.* stream run$' "$unit"
  grep -q '^PartOf=graphical-session.target$' "$unit"
  grep -q '^WantedBy=graphical-session.target$' "$unit"
  grep -q "^Environment=GOTG_CONFIG_DIR=$GOTG_CONFIG_DIR$" "$unit"
  ! grep -q 'graphical-session.target$' <(sed -n '/^\[Install\]/,$p' "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service")
  grep -qx -- "--user reenable gotg-stream-heartbeat.service" "$TEST_TMP/systemctl.log"
}

# The written units enabled as systemctl would, beside systemd's own, and the
# target's start job checked by systemd-analyze. $1 is the target.
verify_units() {
  local target="$1" dir="$TEST_TMP/verify" unit wanted
  rm -rf "$dir"
  mkdir -p "$dir"
  cp "$XDG_CONFIG_HOME"/systemd/user/*.service "$dir/"
  for unit in "$dir"/*.service; do
    while read -r wanted; do
      mkdir -p "$dir/$wanted.wants"
      ln -sf "../${unit##*/}" "$dir/$wanted.wants/"
    done < <(sed -n 's/^WantedBy=//p' "$unit")
  done
  # The link an older client left behind: `host` reenables it away, but must not cycle with it.
  mkdir -p "$dir/$target.wants"
  ln -sf ../gotg-stream-heartbeat.service "$dir/$target.wants/"
  local u
  for u in "$target" "$dir"/*.service; do
    SYSTEMD_UNIT_PATH="$dir:$GOTG_SYSTEMD_USER_UNITS" XDG_RUNTIME_DIR="$TEST_TMP" \
      "$GOTG_SYSTEMD_ANALYZE" --user --man=no verify "$u" 2>&1 || true
  done
}

# 2026-12-30: the desktop booted, systemd found backend -> target -> heartbeat ->
# backend and deleted the backend's start job, so the host stayed down.
@test "the units a Sunshine host writes start with the graphical session, with no ordering cycle" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  local units="$XDG_CONFIG_HOME/systemd/user" unit
  [ -f "$units/gotg-stream-bridge.service" ]
  for unit in gotg-stream-backend gotg-stream-heartbeat gotg-stream-bridge; do
    grep -qx 'After=graphical-session.target' "$units/$unit.service"
    grep -qx 'PartOf=graphical-session.target' "$units/$unit.service"
    ! grep -q '^Before=' "$units/$unit.service"
  done
  [ "$(grep -l '^WantedBy=graphical-session.target$' "$units"/*.service)" = "$units/gotg-stream-backend.service" ]
  grep -qx 'After=gotg-stream-backend.service' "$units/gotg-stream-heartbeat.service"
  run verify_units graphical-session.target
  echo "$output"
  [[ "$output" != *"ordering cycle"* ]]
  [[ "$output" != *"deleted to break"* ]]
  [[ "$output" != *"not found"* ]]
}

@test "the units a Wolf host writes have no ordering cycle through default.target" {
  gotg stream host --backend wolf --name desk
  [ "$status" -eq 0 ]
  run verify_units default.target
  echo "$output"
  [[ "$output" != *"ordering cycle"* ]]
  [[ "$output" != *"not found"* ]]
}

# The check above must see the cycle the desktop saw, or it proves nothing.
@test "verify_units reports the cycle the old heartbeat unit made" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  sed -i '/^After=graphical-session.target$/d' "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
  run verify_units graphical-session.target
  [[ "$output" == *"ordering cycle"* ]]
}

# 2026-12-21: Sunshine was OOM-killed and restarted; BindsTo stopped the
# heartbeat and nothing started it again, so the host left the registry.
@test "the heartbeat is started again whenever the backend is, as the bridge is" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
  grep -q '^BindsTo=gotg-stream-backend.service$' "$unit"
  sed -n '/^\[Install\]/,$p' "$unit" | grep -x 'WantedBy=gotg-stream-backend.service' >/dev/null
}

# The owner's desktop: an RTX 3080 Ti, no lspci, the NVIDIA driver loaded.
nvidia_without_lspci() {
  make_stub "$GOTG_LSPCI" 'exit 127'
  mkdir -p "$GOTG_SYS/class/drm/card1/device" "$GOTG_PROC/driver/nvidia/gpus/0000:01:00.0"
  echo 0x10de >"$GOTG_SYS/class/drm/card1/device/vendor"
  printf 'Model: \t\t NVIDIA GeForce RTX 3080 Ti\nIRQ:   \t\t 180\n' \
    >"$GOTG_PROC/driver/nvidia/gpus/0000:01:00.0/information"
}

@test "an NVIDIA GPU is found without lspci, and its name registered" {
  nvidia_without_lspci
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  grep -q "#stream-backend-nvidia -o" "$TEST_TMP/nix.log"
  [ "$(hosts_json | jq -r '.hosts[0].gpu')" = "NVIDIA GeForce RTX 3080 Ti" ]
}

@test "an NVENC build no cache has is not started: host says so once and encodes in software" {
  nvidia_without_lspci
  NVENC_UNCACHED=1 gotg stream host --name desk
  [ "$status" -eq 0 ]
  [ "$(grep -c "encoding in software" <<<"$stderr")" = 1 ]
  [[ "$stderr" == *"NVIDIA GPU, but the NVENC build is in no cache this machine uses (2 derivations to build, 973.6 MiB to fetch)"* ]]
  run grep -c -- "-nvidia -o" "$TEST_TMP/nix.log"
  [ "$output" = 0 ]
  grep -q "#stream-backend -o" "$TEST_TMP/nix.log"
  echo "Info: Found H.264 encoder: libx264 [software]" >"$GOTG_STATE_DIR/stream-sunshine.log"
  gotg stream status
  [[ "$output" == *"encoder    libx264 [software]; NVIDIA GPU, but the NVENC build is in no cache this machine uses"* ]]
}

@test "--encoder nvidia builds it anyway, and says first what that costs" {
  nvidia_without_lspci
  NVENC_UNCACHED=1 gotg stream host --name desk --encoder nvidia
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"building the NVENC Sunshine here: 2 derivations to build, 973.6 MiB to fetch"* ]]
  grep -q "#stream-backend-nvidia -o" "$TEST_TMP/nix.log"
}

@test "without an NVIDIA GPU, or with --encoder default, the backend is the plain one" {
  gotg stream host --name desk --encoder default
  [ "$status" -eq 0 ]
  grep -q "#stream-backend -o" "$TEST_TMP/nix.log"
  run grep -c nvidia "$TEST_TMP/nix.log"
  [ "$output" = 0 ]
}

@test "an Intel iGPU beside an NVIDIA card does not force VA-API on the plain backend" {
  mkdir -p "$GOTG_SYS/class/drm/card0/device" "$GOTG_SYS/class/drm/card1/device"
  echo 0x8086 >"$GOTG_SYS/class/drm/card0/device/vendor"
  echo 0x10de >"$GOTG_SYS/class/drm/card1/device/vendor"
  gotg stream host --name desk --encoder default
  [ "$status" -eq 0 ]
  run grep -c '^encoder' "$(sunshine_dir)/sunshine.conf"
  [ "$output" = 0 ]
}

@test "an AMD or Intel host encodes through VA-API, never Sunshine's Vulkan probe; NVENC and no GPU are left to Sunshine" {
  # The Deck: Sunshine's own probe chose h264_vulkan, and an hevc_vulkan that
  # streamed two green bands.
  mkdir -p "$GOTG_SYS/class/drm/card0/device"
  echo 0x1002 >"$GOTG_SYS/class/drm/card0/device/vendor"
  gotg stream host --name deck --encoder default
  [ "$status" -eq 0 ]
  grep -qx 'encoder = vaapi' "$(sunshine_dir)/sunshine.conf"
  echo 0x8086 >"$GOTG_SYS/class/drm/card0/device/vendor"
  gotg stream host --name deck
  grep -qx 'encoder = vaapi' "$(sunshine_dir)/sunshine.conf"
  rm -r "$GOTG_SYS/class/drm/card0"
  gotg stream host --name deck
  run grep -c '^encoder' "$(sunshine_dir)/sunshine.conf"
  [ "$output" = 0 ]
  nvidia_without_lspci
  gotg stream host --name desk --encoder nvidia
  grep -q "#stream-backend-nvidia -o" "$TEST_TMP/nix.log"
  run grep -c '^encoder' "$(sunshine_dir)/sunshine.conf"
  [ "$output" = 0 ]
}

@test "GOTG's Sunshine keeps to GOTG's directory and leaves the person's own alone" {
  mkdir -p "$XDG_CONFIG_HOME/sunshine"
  echo '{"env": {}, "apps": [{"name": "Desktop"}]}' >"$XDG_CONFIG_HOME/sunshine/apps.json"
  cp "$XDG_CONFIG_HOME/sunshine/apps.json" "$TEST_TMP/before.json"
  gotg stream host --name desk --port 48010
  [ "$status" -eq 0 ]
  cmp "$TEST_TMP/before.json" "$XDG_CONFIG_HOME/sunshine/apps.json"
  local d
  d="$(sunshine_dir)"
  grep -q "^file_apps = $d/apps.json$" "$d/sunshine.conf"
  grep -q "^credentials_file = $d/credentials.json$" "$d/sunshine.conf"
  grep -q "^cert = $d/credentials/cert.pem$" "$d/sunshine.conf"
  grep -q '^port = 48010$' "$d/sunshine.conf"
  grep -q '^sunshine_name = desk$' "$d/sunshine.conf"
  grep -q '^origin_web_ui_allowed = pc$' "$d/sunshine.conf"
  run jq -c '[.apps[] | [.name, .cmd, .["prep-cmd"][0].do, .["prep-cmd"][0].undo]]' "$d/apps.json"
  local gotg
  gotg="$(readlink -f "$GOTG_BIN")"
  [ "$output" = "[[\"GOTG\",\"$gotg stream picker\",\"$gotg stream prep\",\"$gotg stream undo\"],[\"GOTG game\",\"$gotg stream game\",\"$gotg stream prep --game\",\"$gotg stream undo\"]]" ]
}

@test "the web credentials are generated once, kept 0600, and given to Sunshine" {
  gotg stream host --name desk
  local f="$GOTG_CONFIG_DIR/stream-host.json" pw
  [ "$(stat -c %a "$f")" = 600 ]
  pw="$(jq -r .password "$f")"
  [ "${#pw}" -ge 20 ]
  grep -q "^$GOTG_CONFIG_DIR/stream $(sunshine_dir)/creds.conf --creds gotg $pw$" "$TEST_TMP/sunshine.log"
  gotg stream host --name desk
  [ "$(jq -r .password "$f")" = "$pw" ]
  # Nothing secret goes to the service with the heartbeat.
  run jq -c 'keys' "$GOTG_CONFIG_DIR/stream.json"
  [ "$output" = '["address","backend","capacity","gpu","name","port"]' ]
}

@test "a re-run keeps the credentials Sunshine has, and never truncates the running backend's log" {
  # The stub records the conf it was given, as Sunshine opens its log_path.
  make_stub "$BACKEND/bin/sunshine" \
    'echo "$CONFIGURATION_DIRECTORY $*" >>"'"$TEST_TMP"'/sunshine.log"' \
    'sed -n "s/^log_path = //p" "$1" >>"'"$TEST_TMP"'/logpaths"' \
    'touch "$CONFIGURATION_DIRECTORY/sunshine/credentials.json"'
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMP/logpaths")" = "$GOTG_STATE_DIR/stream-sunshine-creds.log" ]
  [ ! -e "$(sunshine_dir)/creds.conf" ]
  : >"$TEST_TMP/sunshine.log"
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [ ! -s "$TEST_TMP/sunshine.log" ]
  # Sunshine's own file gone: set them again, with the same password.
  rm "$(sunshine_dir)/credentials.json"
  gotg stream host --name desk
  grep -q -- "--creds gotg $(jq -r .password "$GOTG_CONFIG_DIR/stream-host.json")$" "$TEST_TMP/sunshine.log"
}

# A host that ran its backend from one build, before `host` gives it another.
running_on_old_build() {
  gotg stream host --name desk
  mkdir -p "$TEST_TMP/run"
  python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TEST_TMP/run/wayland-1"
  XDG_RUNTIME_DIR="$TEST_TMP/run" gotg stream run
  [ "$(cat "$GOTG_STATE_DIR/stream-running-root")" = "$BACKEND" ]
  cp -r "$BACKEND" "$TEST_TMP/backend-new"
  make_stub "$GOTG_NIX" 'to="'"$TEST_TMP"'/backend-new"; case "$*" in *#gotg-stream-bridge*) to="'"$BRIDGE"'" ;; esac' \
    'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "$to" "$2"; shift; done'
  make_stub "$GOTG_SYSTEMCTL" 'echo "$*" >>"'"$TEST_TMP"'/systemctl.log"' 'case "$*" in *is-active*) echo active ;; esac'
  : >"$TEST_TMP/systemctl.log"
}

@test "a new build under a running backend restarts it when no client is connected" {
  running_on_old_build
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"restarting the backend on the new build (backend-new)"* ]]
  grep -qx -- "--user restart gotg-stream-backend.service gotg-stream-heartbeat.service" "$TEST_TMP/systemctl.log"
  # The same build again: nothing to restart.
  echo "$TEST_TMP/backend-new" >"$GOTG_STATE_DIR/stream-running-root"
  : >"$TEST_TMP/systemctl.log"
  gotg stream host --name desk
  ! grep -q restart "$TEST_TMP/systemctl.log"
}

@test "with a client connected, host leaves the stream alone and says how to switch" {
  running_on_old_build
  make_stub "$TEST_TMP/backend-new/bin/gotg-stream-session" '[ "$1" = --list ] && echo "{\"id\": \"s1\"}"'
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  ! grep -q restart "$TEST_TMP/systemctl.log"
  [[ "$stderr" == *"a client is connected"*"next login"* ]]
  [[ "$stderr" == *"systemctl --user restart gotg-stream-backend gotg-stream-heartbeat"* ]]
  run --separate-stderr "$GOTG_BIN" stream status
  [[ "$output" == *"running the older backend; switch: systemctl --user restart gotg-stream-backend"* ]]
}

@test "--output is gone: a monitor is never captured, and the desk's focus never moves" {
  make_stub "$GOTG_SWAYMSG" 'echo "$*" >>"'"$TEST_TMP"'/sway.log"' \
    'echo "[{\"name\": \"HDMI-A-1\", \"focused\": true}, {\"name\": \"DP-2\", \"active\": true}]"'
  gotg stream host --name desk --output DP-2
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"--output is gone"* ]]
  [ "$(jq -r 'has("output")' "$GOTG_CONFIG_DIR/stream-host.json")" = false ]
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock gotg stream run
  [ "$status" -eq 0 ]
  grep -q '^capture = wlr$' "$(sunshine_dir)/sunshine.conf"
  ! grep -q '^output_name' "$(sunshine_dir)/sunshine.conf"
  gotg stream prep
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"desk cannot stream: it names no screen of its own"* ]]
  gotg stream undo
  ! grep -q focus "$TEST_TMP/sway.log"
}

@test "stream run finds the session's display and picks the capture for the desktop" {
  gotg stream host --name desk
  mkdir -p "$TEST_TMP/run"
  python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$TEST_TMP/run/wayland-1"
  XDG_RUNTIME_DIR="$TEST_TMP/run" XDG_CURRENT_DESKTOP=KDE gotg stream run
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"on wayland-1, capture portal"* ]]
  grep -q '^capture = portal$' "$(sunshine_dir)/sunshine.conf"
  [ "$(tail -n1 "$TEST_TMP/sunshine.log")" = "$GOTG_CONFIG_DIR/stream $(sunshine_dir)/sunshine.conf" ]
  DISPLAY=:1 XDG_CURRENT_DESKTOP=gamescope gotg stream run
  grep -q '^capture = x11$' "$(sunshine_dir)/sunshine.conf"
  mkdir -p "$TEST_TMP/empty"
  XDG_RUNTIME_DIR="$TEST_TMP/empty" gotg stream run
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no display"* ]]
}

# A live session $1 for the session launcher's --list, run by a real process
# ($SESSION_PID); with "game", a kill switch watching it ($KS_PID) that, on
# SIGUSR1, logs and ends the game as the real one does.
live_session() {
  sleep 300 &
  export SESSION_PID=$!
  make_stub "$BACKEND/bin/gotg-stream-session" \
    'case "$1" in --list) kill -0 '"$SESSION_PID"' 2>/dev/null && echo "{\"id\": \"'"$1"'\", \"pid\": '"$SESSION_PID"'}" ;;' \
    '  --sweep) echo sweep >>"'"$TEST_TMP"'/session.log" ;; esac; true'
  [[ "${2:-}" == game ]] || return 0
  bash -c 'trap "echo usr1 >>'"$TEST_TMP"'/ks.log; kill '"$SESSION_PID"'; exit 0" USR1; while :; do sleep 0.1; done' &
  export KS_PID=$!
  mkdir -p "$GOTG_PROC/$KS_PID" "$GOTG_PROC/$SESSION_PID"
  printf '/nix/store/x-gotg-killswitch/bin/gotg-killswitch\0--pid\0%s\0' "$SESSION_PID" >"$GOTG_PROC/$KS_PID/cmdline"
  printf 'HOME=/h\0GOTG_STREAM_SESSION=%s\0' "$1" >"$GOTG_PROC/$KS_PID/environ"
  printf 'gotg-ui\0' >"$GOTG_PROC/$SESSION_PID/cmdline"
}

gone() { ! kill -0 "$1" 2>/dev/null; }

# `run`'s watcher, beside a stand-in Sunshine, on the log Sunshine writes.
start_watcher() {
  sleep 300 &
  SUNSHINE_PID=$!
  load_client_libs
  stream_watch "$SUNSHINE_PID" 2>"$TEST_TMP/watch.err" &
  WATCH_PID=$!
  # It tails from the end, so a line said before tail is up is never heard:
  # say "connected" until it is counted, then put the count back to none.
  wait_for 10 watcher_hears
  sunshine_says "App exited with code [0]"
  wait_for 10 clients_are 0
}
clients_are() { [ "$(jq -r .clients "$GOTG_STATE_DIR/stream-clients.json" 2>/dev/null)" = "$1" ]; }
watcher_hears() {
  sunshine_says "CLIENT CONNECTED"
  [[ "$(jq -r .clients "$GOTG_STATE_DIR/stream-clients.json" 2>/dev/null)" =~ ^[1-9] ]]
}
sunshine_says() { echo "[2026-12-17 22:05:20.000]: Info: $1" >>"$GOTG_STATE_DIR/stream-sunshine.log"; }
stop_watcher() {
  kill "$SUNSHINE_PID" 2>/dev/null || true
  wait_for 5 gone "$WATCH_PID" || true
}

@test "closing Moonlight ends the session's game the menu's way, then the app" {
  fake_sunshine_api
  gotg stream host --name desk --end-after 0
  [ "$(jq -r .end_after "$GOTG_CONFIG_DIR/stream-host.json")" = 0 ]
  live_session s1 game
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  [[ "$(cat "$TEST_TMP/watch.err")" == *"nobody has watched for 0 s: ending the session"* ]]
  stop_watcher
}

@test "a client back within the grace keeps the session; an abrupt close counts too" {
  fake_sunshine_api
  gotg stream host --name desk --end-after 2
  live_session s1 game
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  sleep 0.5 # lint: sleep-ok an absence shorter than the grace
  sunshine_says "CLIENT CONNECTED"
  sleep 3 # lint: sleep-ok past the 2 s grace, the session must still be there
  kill -0 "$SESSION_PID"
  ! grep -q apps/close "$TEST_TMP/api.log" 2>/dev/null
  # Moonlight killed: no goodbye, Sunshine's ping timeout instead.
  sunshine_says "192.168.0.50: Ping Timeout"
  wait_for 3 grep -q '"end_at": "[0-9]' "$GOTG_STATE_DIR/stream-clients.json"
  gotg stream status
  # A slow runner can reach status after the 2 s are up.
  [[ "$output" == *"app        s1, the picker, playing a game, no client for "*"s; ends in "*"s"* ||
    "$output" == *"app        s1, the picker, playing a game, no client for "*"s; ending"* ]]
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  stop_watcher
}

# A request of dan's (or [token]'s) for a game on desk, claimed and playing: its id.
playing_request() {
  local id auth="Authorization: Bearer ${1:-$DAN_TOKEN}"
  jq -nc '{name: "desk", backend: "sunshine", address: "192.168.0.42", port: 47989, gpu: "", capacity: 1,
    protocol: 1, platforms: ["n64"], busy: "", games_hash: ""}' |
    curl -fsS -H "$auth" -X POST --data-binary @- "$GOTG_SERVICE_URL/stream/hosts" >/dev/null
  curl -fsS -H "$auth" -X PUT -d '{"games": ["n64/usa.zelda"]}' "$GOTG_SERVICE_URL/stream/hosts/desk/games" >/dev/null
  id="$(curl -fsS -H "$auth" -X POST -d '{"host": "desk", "game": "n64/usa.zelda", "client": "deck"}' \
    "$GOTG_SERVICE_URL/stream/requests" | jq -r .id)"
  curl -fsS -H "$auth" -X POST -d '{"host": "desk"}' "$GOTG_SERVICE_URL/stream/requests/claim" >/dev/null
  curl -fsS -H "$auth" -X POST -d '{"state": "playing"}' "$GOTG_SERVICE_URL/stream/requests/$id" >/dev/null
  printf '%s' "$id"
}

@test "a client reconnecting with new settings keeps its game while the hold lasts, and no longer" {
  fake_sunshine_api
  gotg stream host --name desk --end-after 0
  local id
  id="$(playing_request)"
  live_session s1 game
  # The live session names its request, as stream_game_play writes it.
  make_stub "$BACKEND/bin/gotg-stream-session" \
    'case "$1" in --list) kill -0 '"$SESSION_PID"' 2>/dev/null && echo "{\"id\": \"s1\", \"pid\": '"$SESSION_PID"', \"request\": \"'"$id"'\"}" ;; esac; true'
  start_watcher
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" -X POST -d '{"hold": 4}' "$GOTG_SERVICE_URL/stream/requests/$id" >/dev/null
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 5 grep -q "the client is reconnecting: the session is kept [0-9]* s more" "$TEST_TMP/watch.err"
  kill -0 "$SESSION_PID"
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  stop_watcher
}

@test "on a host --as another user, the watcher reads the hold as that user" {
  # The request is the owner's; the desk's login got a 404 and the game ended mid-reconnect.
  owner_api
  fake_sunshine_api
  gotg stream host --name desk --end-after 0 --as "$OWNER_API"
  [ "$status" -eq 0 ]
  local id
  id="$(playing_request "$OWNER_TOKEN")"
  live_session s1 game
  make_stub "$BACKEND/bin/gotg-stream-session" \
    'case "$1" in --list) kill -0 '"$SESSION_PID"' 2>/dev/null && echo "{\"id\": \"s1\", \"pid\": '"$SESSION_PID"', \"request\": \"'"$id"'\"}" ;; esac; true'
  # As `stream run` has it under the backend's unit: no GOTG_API_FILE.
  unset GOTG_API_FILE
  start_watcher
  curl -fsS -H "Authorization: Bearer $OWNER_TOKEN" -X POST -d '{"hold": 4}' "$GOTG_SERVICE_URL/stream/requests/$id" >/dev/null
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 5 grep -q "the client is reconnecting: the session is kept [0-9]* s more" "$TEST_TMP/watch.err"
  kill -0 "$SESSION_PID"
  stop_watcher
  # Still held: left running, they kept bats waiting on its output.
  kill "$KS_PID" "$SESSION_PID" 2>/dev/null || true
}

@test "a launch whose client never connects is ended after the grace" {
  # Moonlight's "Initial Ping Timeout": no CONNECTED, no DISCONNECTED, and the
  # app kept the host busy until somebody ended it by hand.
  fake_sunshine_api
  gotg stream host --name desk --end-after 0
  export GOTG_STREAM_CONNECT_GRACE=2 GOTG_STREAM_WATCH_LOOK=0
  start_watcher
  live_session s1 game
  wait_for 5 grep -q "no client connected in 2 s: ending the session" "$TEST_TMP/watch.err"
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  stop_watcher
}

@test "a launch whose client connects in the grace is not ended" {
  fake_sunshine_api
  gotg stream host --name desk --end-after 0
  export GOTG_STREAM_CONNECT_GRACE=2 GOTG_STREAM_WATCH_LOOK=0
  start_watcher
  live_session s1 game
  sunshine_says "CLIENT CONNECTED"
  wait_for 5 clients_are 1
  sleep 3 # lint: sleep-ok past the 2 s connect grace, the session must still be there
  kill -0 "$SESSION_PID"
  ! grep -q "ending the session" "$TEST_TMP/watch.err"
  stop_watcher
  kill "$KS_PID" "$SESSION_PID" 2>/dev/null || true
}

@test "a game that exits takes its clients with it, so a later client's leaving ends the session" {
  # 2026-12-19: two games exited on their own (no DISCONNECTED), the count
  # read 3, and a crashed client's game ran on past --end-after.
  fake_sunshine_api
  gotg stream host --name desk --end-after 2
  live_session s1 game
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "App exited with code [0]"
  sunshine_says "Executing Undo Cmd: [gotg stream undo]"
  sunshine_says "Process terminated"
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "App exited with code [0]"
  sunshine_says "Process terminated"
  sunshine_says "CLIENT CONNECTED"
  wait_for 3 grep -q '"clients": 1' "$GOTG_STATE_DIR/stream-clients.json"
  gotg stream status
  [[ "$output" == *"app        s1, the picker, playing a game, a client watching"* ]]
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 3 grep -q '"end_at": "[0-9]' "$GOTG_STATE_DIR/stream-clients.json"
  [ "$(jq -r .clients "$GOTG_STATE_DIR/stream-clients.json")" = 0 ]
  gotg stream status
  [[ "$output" == *"app        s1, the picker, playing a game, no client for "*"s; ends in "*"s"* ||
    "$output" == *"app        s1, the picker, playing a game, no client for "*"s; ending"* ]]
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  stop_watcher
}

@test "a session that ends with only its undo takes its clients with it, so a later client's leaving ends the session" {
  # 2027-01-01 (#576): a session ended on Undo Cmd alone (no DISCONNECTED, no
  # App exited), the count stayed one high, and the Deck's leaving kept GTA VI.
  fake_sunshine_api
  gotg stream host --name desk --end-after 2
  live_session s1 game
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "Executing Undo Cmd: [gotg stream undo]"
  sunshine_says "CLIENT CONNECTED"
  wait_for 3 grep -q '"clients": 1' "$GOTG_STATE_DIR/stream-clients.json"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 3 grep -q '"end_at": "[0-9]' "$GOTG_STATE_DIR/stream-clients.json"
  [ "$(jq -r .clients "$GOTG_STATE_DIR/stream-clients.json")" = 0 ]
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  stop_watcher
}

@test "a picker playing nothing ends as its client leaves, so the owner's next launch is not refused" {
  # 2026-12-18: closing the picker stream left the desktop "busy: streaming"
  # and Sunshine running the app; a game chosen within 30 s could not start.
  fake_sunshine_api
  gotg stream host --name desk
  live_session s1
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 5 gone "$SESSION_PID"
  grep -q "POST https://127.0.0.1:47990/api/apps/close" "$TEST_TMP/api.log"
  [[ "$(cat "$TEST_TMP/watch.err")" == *"the client left: ending the session"* ]]
  stop_watcher
}

@test "undo tells the registry at once that the host is free" {
  gotg stream host --name desk
  admin_busy() { curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$GOTG_SERVICE_URL/stream/hosts?version=2" | jq -r '.hosts[0].busy'; }
  live_session s1
  gotg stream beat
  [ "$(admin_busy)" = "streaming the picker" ]
  kill "$SESSION_PID"
  rm -f "$GOTG_STATE_DIR/stream-beat.json"
  gotg stream undo
  [ "$status" -eq 0 ]
  wait_for 10 test -s "$GOTG_STATE_DIR/stream-beat.json"
  [ "$(admin_busy)" = "" ]
}

@test "--end-after never keeps Sunshine's own way, and says so" {
  fake_sunshine_api
  gotg stream host --name desk --end-after never
  gotg stream host --name desk
  [ "$(jq -r .end_after "$GOTG_CONFIG_DIR/stream-host.json")" = never ]
  live_session s1 game
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 10 grep -q '"since": "[0-9]' "$GOTG_STATE_DIR/stream-clients.json"
  kill -0 "$SESSION_PID"
  gotg stream status
  [[ "$output" == *"app        s1, the picker, playing a game, no client for "*"s; kept (--end-after never)"* ]]
  stop_watcher
  kill "$KS_PID" "$SESSION_PID" 2>/dev/null || true
  gotg stream host --name desk --end-after soon
  [ "$status" -ne 0 ]
}

@test "the real kill switch's SIGUSR1 is its menu's Exit: the game stopped, then its saves pushed" {
  local ks
  ks="$(command -v gotg-killswitch 2>/dev/null || true)"
  [[ -n "$ks" ]] || skip "gotg-killswitch is not on PATH"
  make_stub "$TEST_TMP/client" 'echo "$*" >>"'"$TEST_TMP"'/client.log"'
  sleep 30 &
  local game=$!
  "$ks" --pid "$game" --poll-ms 50 --grace-ms 500 --quiet --no-overlay \
    --saves env-n64 --client "$TEST_TMP/client" &
  local watcher=$!
  # Its USR1 handler set (SigCgt bit 10): sent sooner, the default action killed it.
  wait_for 10 handles_signal "$watcher" USR1
  kill -USR1 "$watcher"
  wait_for 10 gone "$watcher"
  gone "$game"
  [ "$(cat "$TEST_TMP/client.log")" = "saves push env-n64" ]
}

@test "stream end stops the game and pushes its saves, or closes the picker" {
  fake_sunshine_api
  gotg stream host --name desk
  gotg stream end
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"no session is running"* ]]
  live_session s1 game
  gotg stream status
  [[ "$output" == *"app        s1, the picker, playing a game"* ]]
  gotg stream end
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  ! grep -q apps/close "$TEST_TMP/api.log" 2>/dev/null
  live_session s2
  gotg stream end
  [ "$status" -eq 0 ]
  grep -q "POST https://127.0.0.1:47990/api/apps/close" "$TEST_TMP/api.log"
  gotg stream status
  [[ "$output" == *"app        none"* ]]
}

# A process of session <id> under $GOTG_PROC: argv, and a TERM it obeys or not.
session_process() {
  local id="$1" argv="$2" deaf="${3:-}" pid
  if [[ -n "$deaf" ]]; then
    bash -c 'trap "" TERM; while :; do sleep 0.1; done' >/dev/null 2>&1 3>&- &
  else
    sleep 300 >/dev/null 2>&1 3>&- &
  fi
  pid=$!
  mkdir -p "$GOTG_PROC/$pid"
  # shellcheck disable=SC2086 # split into argv on purpose
  printf '%s\0' $argv >"$GOTG_PROC/$pid/cmdline"
  if [[ -n "$id" ]]; then
    printf 'HOME=/h\0GOTG_STREAM_SESSION=%s\0' "$id" >"$GOTG_PROC/$pid/environ"
  else
    printf 'HOME=/h\0' >"$GOTG_PROC/$pid/environ"
  fi
  echo "$pid"
}

@test "Moonlight's Quit: undo stops what the ended session left, deaf or not, and nothing else" {
  fake_sunshine_api
  gotg stream host --name desk
  export GOTG_STREAM_LEFTOVER_WAIT=2
  # s1 was Quit: Sunshine took the picker, its game led a group of its own.
  local game deaf saves other mine
  game="$(session_process s1 "/nix/store/x-ares/bin/ares --fullscreen")"
  deaf="$(session_process s1 "/nix/store/x-gamescope/bin/gamescope -- ares" deaf)"
  saves="$(session_process s1 "bash /nix/store/x-gotg/bin/gotg saves watch env-n64 --follow 1")"
  mine="$(session_process "" "/usr/bin/firefox")"
  # A session that still runs keeps everything it has.
  live_session s2
  other="$(session_process s2 "/nix/store/x-ares/bin/ares")"
  # A process whose environ cannot be read (another user's) says nothing.
  sleep 300 &
  local theirs=$!
  mkdir -p "$GOTG_PROC/$theirs/environ"
  printf 'sleep\0' >"$GOTG_PROC/$theirs/cmdline"
  gotg stream undo
  [ "$status" -eq 0 ]
  kill "$theirs"
  [[ "$stderr" != *environ* ]]
  [[ "$stderr" == *"stopping what it left running"* ]]
  [[ "$stderr" == *"still running 2 s after SIGTERM, killed: $deaf"* ]]
  wait_for 3 gone "$game"
  wait_for 3 gone "$deaf"
  kill -0 "$saves" && kill -0 "$mine" && kill -0 "$other" && kill -0 "$SESSION_PID"
  grep -q sweep "$TEST_TMP/session.log"
  gotg stream undo
  [[ "$stderr" != *"stopping what it left running"* ]]
  kill "$saves" "$mine" "$other" "$SESSION_PID"
}

@test "a client gone without a word, a sleeping Deck, ends the session after the grace" {
  fake_sunshine_api
  gotg stream host --name desk --end-after 1
  live_session s1 game
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  # No CLIENT DISCONNECTED ever comes: Sunshine's pings time out instead.
  sunshine_says "192.168.0.80: Ping Timeout"
  wait_for 10 gone "$SESSION_PID"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  stop_watcher
}

@test "stream status inside a streamed session still finds the session" {
  fake_sunshine_api
  gotg stream host --name desk
  live_session s1
  GOTG_STREAM_SESSION=s1 gotg stream status
  [[ "$output" == *"app        s1, the picker"* ]]
  kill "$SESSION_PID"
}

@test "stream pair sends the PIN with the pending request's id and GOTG's credentials" {
  gotg stream host --name desk
  fake_sunshine_api
  export PENDING='{"pairings": [{"id": "0123456789abcdef0123456789abcdef", "name": "steamdeck", "address": "192.168.0.80"}]}'
  gotg stream pair 1234
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"steamdeck is paired"* ]]
  grep -q "^POST https://127.0.0.1:47990/api/pin {\"pairing_id\":\"0123456789abcdef0123456789abcdef\",\"pin\":\"1234\",\"name\":\"steamdeck\"} user = \"gotg:$(jq -r .password "$GOTG_CONFIG_DIR/stream-host.json")\"$" "$TEST_TMP/api.log"
  gotg stream pair 9999
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"did not pair"* ]]
}

@test "stream pair with nobody waiting, or two, says what to do" {
  gotg stream host --name desk
  fake_sunshine_api
  gotg stream pair 1234
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"choose this host in Moonlight first"* ]]
  export PENDING='{"pairings": [{"id": "0123456789abcdef0123456789abcdef", "name": "deck"}, {"id": "fedcba9876543210fedcba9876543210", "name": "tv"}]}'
  gotg stream pair 1234
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"deck, tv"*"--client"* ]]
  gotg stream pair 1234 --client tv
  [ "$status" -eq 0 ]
  grep -q '"pairing_id":"fedcba9876543210fedcba9876543210"' "$TEST_TMP/api.log"
  gotg stream pair 12a4
  [ "$status" -ne 0 ]
}

@test "stream status says what the backend encodes with, which screen, who is paired and the registry" {
  make_stub "$GOTG_SWAYMSG" 'echo "[]"'
  gotg stream host --name desk
  fake_sunshine_api
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  echo "[2026-12-17 18:00:00]: Info: Found H.264 encoder: h264_nvenc [nvenc]" >"$GOTG_STATE_DIR/stream-sunshine.log"
  gotg stream status
  [ "$status" -eq 0 ]
  [[ "$output" == *"backend    active, backend"* ]]
  [[ "$output" == *"encoder    h264_nvenc [nvenc]"* ]]
  [[ "$output" == *"screen     none of its own, capture"* ]]
  [[ "$output" == *"paired     steamdeck"* ]]
  [[ "$output" == *"registry   listed, seen"* ]]
  [[ "$output" == *"uhid       not writable"* ]]
}

@test "a heartbeat refused for want of the grant says why once and stops" {
  gotg stream host --name desk
  admin stream revoke dan
  GOTG_STREAM_HEARTBEAT=0 gotg stream beat --loop
  [ "$status" -eq 77 ]
  [[ "$stderr" == *"may not host streams (HTTP 403)"*"gotg admin stream grant dan"* ]]
  grep -q '^RestartPreventExitStatus=77$' "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
  gotg stream status
  [[ "$output" == *"registry   not listed: refused (HTTP 403)"* ]]
}

@test "--keep-awake holds off sleep for as long as the heartbeat runs" {
  make_stub "$TEST_TMP/bin/systemd-inhibit" 'exec "$@"'
  GOTG_SYSTEMD_INHIBIT="$TEST_TMP/bin/systemd-inhibit" gotg stream host --name desk --keep-awake
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$TEST_TMP/bin/systemd-inhibit --what=sleep:idle .* stream beat --loop$" \
    "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
}

@test "gotg update moves the stream root with the others" {
  gotg stream host --name desk
  : >"$TEST_TMP/nix.log"
  load_client_libs
  run stream_update_root "$GOTG_LIBRARY"
  [ "$status" -eq 0 ]
  grep -q "build $GOTG_LIBRARY#stream-backend-nvidia -o $GOTG_STATE_DIR/stream" "$TEST_TMP/nix.log"
}

@test "a host made by hand keeps its paired clients when host takes over" {
  local old="$GOTG_STATE_DIR/stream-host"
  mkdir -p "$old"
  echo '{"root": {"uniqueid": "DESKTOP-ID", "named_devices": [{"name": "steamdeck"}]}}' >"$old/sunshine_state.json"
  echo key >"$old/key.pem"
  echo cert >"$old/cert.pem"
  printf 'file_state = %s\npkey = %s\ncert = %s\ncapture = wlr\n' \
    "$old/sunshine_state.json" "$old/key.pem" "$old/cert.pem" >"$old/sunshine.conf"
  gotg stream host --name desktop
  [ "$status" -eq 0 ]
  [ "$(jq -r .root.uniqueid "$(sunshine_dir)/state.json")" = DESKTOP-ID ]
  [ "$(cat "$(sunshine_dir)/credentials/key.pem")" = key ]
  [ "$(cat "$(sunshine_dir)/credentials/cert.pem")" = cert ]
  [ "$(stat -c %a "$(sunshine_dir)/credentials/key.pem")" = 600 ]
  # Taken once: the host's own state is never overwritten by the old one.
  echo '{"root": {"uniqueid": "NEW"}}' >"$(sunshine_dir)/state.json"
  gotg stream host --name desktop
  [ "$(jq -r .root.uniqueid "$(sunshine_dir)/state.json")" = NEW ]
}

@test "wolf's app names the launcher under the root, not a bare command" {
  gotg stream host --backend wolf --name desk
  [ "$status" -eq 0 ]
  grep -q "run_cmd = \"$GOTG_STATE_DIR/stream/bin/gotg-stream-session\"" "$XDG_CONFIG_HOME/wolf/config.toml"
  grep -q "#stream-backend -o" "$TEST_TMP/nix.log"
}

@test "wolf gets the GOTG app once, as a process runner" {
  gotg stream host --backend wolf --name desk --capacity 3
  gotg stream host --backend wolf --name desk --capacity 3
  [ "$status" -eq 0 ]
  [ "$(grep -c '^title = "GOTG"$' "$XDG_CONFIG_HOME/wolf/config.toml")" -eq 1 ]
  grep -q "run_cmd = \"$GOTG_STATE_DIR/stream/bin/gotg-stream-session\"" "$XDG_CONFIG_HOME/wolf/config.toml"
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
  [ "$(jq -c '[.hosts[].self]' <<<"$output")" = '[true,false]' ]
}

@test "stream hosts with nothing registered says how to add one" {
  gotg stream hosts
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"gotg stream host"* ]]
}

@test "stream stop takes the host off the list" {
  gotg stream host --name desk
  local units="$XDG_CONFIG_HOME/systemd/user"
  mkdir -p "$units/gotg-stream-backend.service.d"
  echo '[Unit]' >"$units/gotg-stream-backend.service.d/session.conf"
  gotg stream stop
  [ "$status" -eq 0 ]
  [ ! -e "$units/gotg-stream-backend.service.d" ]
  grep -q "disable --now" "$TEST_TMP/systemctl.log"
  [ "$(hosts_json | jq '.hosts | length')" = 0 ]
  [ ! -e "$XDG_CONFIG_HOME/systemd/user/gotg-stream-backend.service" ]
  [ ! -e "$GOTG_CONFIG_DIR/stream" ]
  [ ! -e "$GOTG_CONFIG_DIR/stream-host.json" ]
  [ ! -e "$GOTG_CONFIG_DIR/stream.json" ]
  [ ! -L "$GOTG_STATE_DIR/stream" ]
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

# --- the browser bridge ----------------------------------------------------------

@test "host builds the bridge from the library and starts its unit with the backend" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  grep -q "build $GOTG_LIBRARY#gotg-stream-bridge -o $GOTG_STATE_DIR/stream-bridge --max-jobs 2 --cores 4" "$TEST_TMP/nix.log"
  [ "$(readlink "$GOTG_STATE_DIR/stream-bridge")" = "$BRIDGE" ]
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service"
  grep -q '^BindsTo=gotg-stream-backend.service$' "$unit"
  grep -q '^After=gotg-stream-backend.service$' "$unit"
  grep -q "^ExecStart=$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge serve$" "$unit"
  grep -q '^WantedBy=gotg-stream-backend.service$' "$unit"
  grep -q "^Environment=GOTG_BRIDGE_STATE=$GOTG_STATE_DIR/bridge$" "$unit"
  grep -q "enable --now gotg-stream-bridge.service" "$TEST_TMP/systemctl.log"
}

@test "host --address with a LAN and a tailnet address registers both, the first as address, and offers browsers both" {
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" bin="$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge"
  gotg stream host --name desk --address 192.168.0.59,100.122.87.62
  [ "$status" -eq 0 ]
  [ "$(jq -r .address "$GOTG_CONFIG_DIR/stream.json")" = 192.168.0.59 ]
  [ "$(hosts_json | jq -r '.hosts[0].address')" = 192.168.0.59 ]
  [ "$(hosts_json | jq -c '.hosts[0].addresses')" = '["192.168.0.59","100.122.87.62"]' ]
  [[ "$stderr" == *"clients try, in order: 192.168.0.59, 100.122.87.62"* ]]
  grep -q "^ExecStart=$bin serve --address 192.168.0.59,100.122.87.62$" "$unit"
  gotg stream hosts
  [[ "$output" == *"desk"$'\t'"sunshine"$'\t'"192.168.0.59:47989,100.122.87.62:47989"$'\t'* ]]
  # A re-run keeps the list; one address hands the bridge every interface again.
  gotg stream host
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve --address 192.168.0.59,100.122.87.62$" "$unit"
  [ "$(hosts_json | jq -c '.hosts[0].addresses')" = '["192.168.0.59","100.122.87.62"]' ]
  gotg stream host --address 192.168.0.59
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve$" "$unit"
  [ "$(hosts_json | jq -c '.hosts[0].addresses')" = '["192.168.0.59"]' ]
  gotg stream host --address "192.168.0.59,a b"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"a list of IP addresses"* ]]
}

@test "host with no tailnet leaves the bridge on every interface, and status says so" {
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" bin="$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge"
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve$" "$unit"
  [ "$(jq -r .browser_auto "$GOTG_CONFIG_DIR/stream-host.json")" = true ]
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  [[ "$output" == *"offers     every interface it finds (no tailnet here; --address <lan>,<tailnet> names them)"* ]]
  [ "$(hosts_json | jq -c '.hosts[0].addresses')" = '["192.168.0.42"]' ]
}

@test "host on the tailnet registers the default route's address and offers browsers the tailnet's too" {
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" bin="$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge"
  tailnet_up
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [ "$(jq -r .address "$GOTG_CONFIG_DIR/stream.json")" = 192.168.0.42 ]
  [ "$(hosts_json | jq -r '.hosts[0].address')" = 192.168.0.42 ]
  [ "$(hosts_json | jq -c '.hosts[0].addresses')" = '["192.168.0.42","100.122.87.62"]' ]
  grep -q "^ExecStart=$bin serve --address 192.168.0.42,100.122.87.62$" "$unit"
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  [[ "$output" == *"addresses  192.168.0.42, 100.122.87.62 (Moonlight clients try them in order)"* ]]
  [[ "$output" == *"offers     192.168.0.42, 100.122.87.62 (the default route and the tailnet, picked by gotg)"* ]]
  # No tailscale CLI: tailscale0's own address.
  rm "$GOTG_TAILSCALE"
  make_stub "$GOTG_IP" 'case "$*" in' \
    '  *"addr show dev tailscale0"*) echo "5: tailscale0    inet 100.64.0.7/32 scope global tailscale0\\       valid_lft forever" ;;' \
    '  *) echo "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.42 uid 1000" ;; esac'
  gotg stream host
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve --address 192.168.0.42,100.64.0.7$" "$unit"
}

@test "an --address list is kept as given, on the tailnet or off it" {
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" bin="$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge"
  tailnet_up
  gotg stream host --name desk --address 192.168.0.59,100.64.0.9
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve --address 192.168.0.59,100.64.0.9$" "$unit"
  gotg stream host
  grep -q "^ExecStart=$bin serve --address 192.168.0.59,100.64.0.9$" "$unit"
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  [[ "$output" == *"offers     192.168.0.59, 100.64.0.9 (as --address gave)"* ]]
  : >"$TEST_TMP/systemctl.log"
  load_client_libs
  run stream_update_root "$GOTG_LIBRARY"
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve --address 192.168.0.59,100.64.0.9$" "$unit"
  ! grep -q "try-restart gotg-stream-bridge.service" "$TEST_TMP/systemctl.log"
}

@test "gotg update gives a host set up before the tailnet default its tailnet address" {
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" bin="$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge"
  gotg stream host --name desk
  # What an older gotg wrote: no browser_auto.
  jq 'del(.browser_auto)' "$GOTG_CONFIG_DIR/stream-host.json" >"$TEST_TMP/local.json"
  cp "$TEST_TMP/local.json" "$GOTG_CONFIG_DIR/stream-host.json"
  tailnet_up
  : >"$TEST_TMP/systemctl.log"
  load_client_libs
  run stream_update_root "$GOTG_LIBRARY"
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$bin serve --address 192.168.0.42,100.122.87.62$" "$unit"
  grep -q "try-restart gotg-stream-bridge.service" "$TEST_TMP/systemctl.log"
  [[ "$output" == *"now offers browsers 192.168.0.42, 100.122.87.62"* ]]
}

@test "host pairs the bridge with GOTG's Sunshine by itself, and a second run leaves it paired" {
  unpaired_bridge
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"the browser bridge is paired with GOTG's Sunshine"* ]]
  grep -q '^pair --json --host-port 47989$' "$TEST_TMP/bridge.log"
  grep -q '^POST https://127.0.0.1:47990/api/pin {"pairing_id":"b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0","pin":"5172","name":"GOTG browser"}' "$TEST_TMP/api.log"
  [ -e "$TEST_TMP/bridge-paired" ]
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [ "$(grep -c '^pair ' "$TEST_TMP/bridge.log")" = 1 ]
}

@test "the PIN goes to the bridge's own pairing, never to a Moonlight client waiting beside it" {
  unpaired_bridge
  # Listed first, and still waiting while the bridge does.
  export STRANGER=1 PENDING='{"pairings": [{"id": "0123456789abcdef0123456789abcdef", "name": "steamdeck"}]}'
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  ! grep -q '"pairing_id":"0123456789abcdef0123456789abcdef"' "$TEST_TMP/api.log"
  grep -q '"pairing_id":"b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0"' "$TEST_TMP/api.log"
}

@test "a stale pairing in Sunshine is cleared by a restart when nobody is connected" {
  unpaired_bridge
  : >"$TEST_TMP/sunshine-stale"
  make_stub "$GOTG_SYSTEMCTL" 'echo "$*" >>"'"$TEST_TMP"'/systemctl.log"' \
    'case "$*" in "--user restart gotg-stream-backend.service"*) rm -f "'"$TEST_TMP"'/sunshine-stale" "'"$TEST_TMP"'/bridge-pending" ;; esac'
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"restarting GOTG's Sunshine (nobody is connected)"* ]]
  grep -q "restart gotg-stream-backend.service gotg-stream-bridge.service gotg-stream-heartbeat.service" "$TEST_TMP/systemctl.log"
  [ "$(grep -c '^pair ' "$TEST_TMP/bridge.log")" = 2 ]
  [ -e "$TEST_TMP/bridge-paired" ]
}

@test "with a client connected, a stale pairing is left for later and said so" {
  unpaired_bridge
  : >"$TEST_TMP/sunshine-stale"
  mkdir -p "$GOTG_STATE_DIR"
  echo '{"clients": 1, "since": "", "end_at": ""}' >"$GOTG_STATE_DIR/stream-clients.json"
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"a client is connected, so it was left alone"* ]]
  ! grep -q "restart gotg-stream-backend" "$TEST_TMP/systemctl.log"
  [ ! -e "$TEST_TMP/bridge-paired" ]
}

@test "a bridge that never starts is said, and the Moonlight host still comes up" {
  : >"$TEST_TMP/bridge-down"
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"the browser bridge did not start"*"journalctl --user -u gotg-stream-bridge.service"* ]]
  [[ "$stderr" == *"desk is streaming with sunshine"* ]]
}

@test "the bridge unit made by hand is replaced, its root and pairing kept" {
  local units="$XDG_CONFIG_HOME/systemd/user"
  mkdir -p "$units" "$GOTG_STATE_DIR/bridge"
  printf '[Service]\nExecStart=/nix/store/old-gotg-stream-bridge/bin/gotg-stream-bridge serve\n' >"$units/gotg-stream-bridge.service"
  echo paired-by-hand >"$GOTG_STATE_DIR/bridge/data.json"
  gotg stream host --name desktop
  [ "$status" -eq 0 ]
  grep -q "^ExecStart=$GOTG_STATE_DIR/stream-bridge/bin/gotg-stream-bridge serve$" "$units/gotg-stream-bridge.service"
  [ "$(cat "$GOTG_STATE_DIR/bridge/data.json")" = paired-by-hand ]
  ! grep -q '^pair ' "$TEST_TMP/bridge.log"
}

@test "status shows the bridge, its pairing, and a firewall to open when the service cannot reach it" {
  gotg stream host --name desk
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  [ "$status" -eq 0 ]
  [[ "$output" == *"bridge     active, bridge"* ]]
  [[ "$output" == *"browser    paired with GOTG's Sunshine"* ]]
  [[ "$output" == *"reach      not reachable: the bridge on desk (192.168.0.42:48100)"* ]]
  [[ "$output" == *"TCP 48100 from the GOTG service and UDP 48110-48119 from browsers"* ]]
  rm "$TEST_TMP/bridge-paired"
  gotg stream status
  [[ "$output" == *"browser    not paired with GOTG's Sunshine; run: gotg stream host"* ]]
}

@test "stream stop removes the bridge's unit, root and pairing" {
  gotg stream host --name desk
  mkdir -p "$GOTG_STATE_DIR/bridge"
  gotg stream stop
  [ "$status" -eq 0 ]
  grep -q "disable --now gotg-stream-bridge.service" "$TEST_TMP/systemctl.log"
  [ ! -e "$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" ]
  [ ! -L "$GOTG_STATE_DIR/stream-bridge" ]
  [ ! -e "$GOTG_STATE_DIR/bridge" ]
}

@test "gotg update moves the bridge's root with the backend's" {
  gotg stream host --name desk
  : >"$TEST_TMP/nix.log"
  load_client_libs
  run stream_update_root "$GOTG_LIBRARY"
  [ "$status" -eq 0 ]
  grep -q "build $GOTG_LIBRARY#gotg-stream-bridge -o $GOTG_STATE_DIR/stream-bridge" "$TEST_TMP/nix.log"
}

@test "a Wolf host gets no bridge from host" {
  GOTG_WOLF_CONFIG="$TEST_TMP/wolf.toml" gotg stream host --name desk --backend wolf
  [ "$status" -eq 0 ]
  ! grep -q "gotg-stream-bridge" "$TEST_TMP/nix.log"
  [ ! -e "$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service" ]
}

@test "a bridge from before paired is said to be older, not down, and is not asked to pair" {
  gotg stream host --name desk
  : >"$TEST_TMP/bridge-old"
  : >"$TEST_TMP/bridge.log"
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  [ "$status" -eq 0 ]
  [[ "$output" == *"browser    unknown: this bridge is older than this gotg; run: gotg stream host"* ]]
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"older than this gotg, so it was not asked to pair; run gotg update, then gotg stream host"* ]]
  ! grep -q '^pair ' "$TEST_TMP/bridge.log"
}

@test "a library whose gotg has no bridge says to update, and leaves the running bridge alone" {
  gotg stream host --name desk
  local unit="$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service"
  echo 'hand-made' >"$unit"
  OLD_LIBRARY=1 gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"this library's gotg is older than this command and has no gotg-stream-bridge; run: gotg update"* ]]
  [[ "$stderr" != *"does not provide attribute"* ]]
  [ "$(cat "$unit")" = hand-made ]
  [[ "$stderr" == *"desk is streaming with sunshine"* ]]
}

# --- a re-run keeps what was set ----------------------------------------------------

@test "host run again without flags keeps the name and every setting the last run gave" {
  make_stub "$TEST_TMP/bin/systemd-inhibit" 'exec "$@"'
  export GOTG_SYSTEMD_INHIBIT="$TEST_TMP/bin/systemd-inhibit"
  gotg stream host --name desktop --port 48000 --capacity 2 --gpu "Big GPU" --address 192.168.1.5 \
    --keep-awake --encoder default --end-after 90
  [ "$status" -eq 0 ]
  local before
  before="$(jq -c . "$GOTG_CONFIG_DIR/stream.json")"
  # The hostname and the default route both say something else now.
  make_stub "$GOTG_IP" 'echo "1.1.1.1 via 192.168.0.1 dev eth0 src 192.168.0.99 uid 1000"'
  gotg stream host
  [ "$status" -eq 0 ]
  [ "$(jq -c . "$GOTG_CONFIG_DIR/stream.json")" = "$before" ]
  [[ "$stderr" == *"keeping the address 192.168.1.5 (this machine's default route is 192.168.0.99; --address changes it)"* ]]
  [ "$(jq -r '"\(.keep_awake) \(.encoder) \(.attr) \(.end_after)"' "$GOTG_CONFIG_DIR/stream-host.json")" = \
    "true default stream-backend 90" ]
  grep -q "^ExecStart=$TEST_TMP/bin/systemd-inhibit " "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
  [ "$(hosts_json | jq -c '[.hosts[].name]')" = '["desktop"]' ]
}

@test "a new --name takes the old one off the list rather than leaving a second host" {
  gotg stream host --name nixos
  gotg stream host --name desktop
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"nixos is off the list"* ]]
  [ "$(hosts_json | jq -c '[.hosts[].name]')" = '["desktop"]' ]
}

@test "--no-keep-awake undoes --keep-awake" {
  make_stub "$TEST_TMP/bin/systemd-inhibit" 'exec "$@"'
  GOTG_SYSTEMD_INHIBIT="$TEST_TMP/bin/systemd-inhibit" gotg stream host --name desk --keep-awake
  gotg stream host --no-keep-awake
  [ "$status" -eq 0 ]
  ! grep -q systemd-inhibit "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
  [ "$(jq -r .keep_awake "$GOTG_CONFIG_DIR/stream-host.json")" = false ]
}

# --- whose host it is -----------------------------------------------------------------

# A second credential, for the user the website signs in as: what `--as` is given.
owner_api() {
  local code token
  code="$(GOTG_ADMIN_TOKEN=admin-token "$GOTG_BIN" admin invite web-desktop --user web 2>/dev/null | grep -o 'gotgi_[A-Za-z0-9_-]*' | head -1)"
  token="$(curl -fsS -X POST "$GOTG_SERVICE_URL/claim" -d "{\"code\": \"$code\"}" | jq -r .token)"
  admin stream grant web
  export OWNER_API="$GOTG_CONFIG_DIR/stream-api.json" OWNER_TOKEN="$token"
  jq -n --arg url "$GOTG_SERVICE_URL" --arg token "$token" '{url: $url, token: $token}' >"$OWNER_API"
  chmod 600 "$OWNER_API"
}

names_for() { hosts_json "$1" | jq -c '[.hosts[] | select(.shared | not) | .name]'; }

@test "host --as registers the host as that credential's user, and its units keep it" {
  owner_api
  gotg stream host --name desktop --as "$OWNER_API"
  [ "$status" -eq 0 ]
  [ "$(names_for "$OWNER_TOKEN")" = '["desktop"]' ]
  [ "$(names_for "$DAN_TOKEN")" = '[]' ]
  local units="$XDG_CONFIG_HOME/systemd/user"
  grep -qx "Environment=GOTG_API_FILE=$OWNER_API" "$units/gotg-stream-heartbeat.service"
  grep -qx "Environment=GOTG_API_FILE=$OWNER_API" "$units/gotg-stream-bridge.service"
  ! grep -q GOTG_API_FILE "$units/gotg-stream-backend.service"
  # The heartbeat as the unit runs it.
  GOTG_API_FILE="$OWNER_API" gotg stream beat
  [ "$status" -eq 0 ]
  # Run again without --as: still the owner's.
  gotg stream host
  [ "$status" -eq 0 ]
  grep -qx "Environment=GOTG_API_FILE=$OWNER_API" "$units/gotg-stream-heartbeat.service"
  [ "$(names_for "$DAN_TOKEN")" = '[]' ]
}

@test "status asks as the owner: who it is, the registry, and the reach" {
  owner_api
  gotg stream host --name desktop --as "$OWNER_API"
  make_stub "$GOTG_SYSTEMCTL" 'case "$*" in *is-active*) echo active ;; esac'
  gotg stream status
  [ "$status" -eq 0 ]
  [[ "$output" == *"owner      web ($OWNER_API)"* ]]
  [[ "$output" == *"registry   listed, seen"* ]]
  [[ "$output" == *"reach      not reachable: the bridge on desktop"* ]]
}

@test "the drop-ins made by hand are adopted: the host stays their user's" {
  owner_api
  local units="$XDG_CONFIG_HOME/systemd/user" unit
  for unit in gotg-stream-heartbeat gotg-stream-bridge; do
    mkdir -p "$units/$unit.service.d"
    printf '[Service]\nEnvironment=GOTG_API_FILE=%s\n' "$OWNER_API" >"$units/$unit.service.d/owner.conf"
  done
  gotg stream host --name desktop
  [ "$status" -eq 0 ]
  [ "$(names_for "$OWNER_TOKEN")" = '["desktop"]' ]
  [ "$(names_for "$DAN_TOKEN")" = '[]' ]
  grep -qx "Environment=GOTG_API_FILE=$OWNER_API" "$units/gotg-stream-heartbeat.service"
  grep -qx "Environment=GOTG_API_FILE=$OWNER_API" "$units/gotg-stream-bridge.service"
  [ -f "$units/gotg-stream-heartbeat.service.d/owner.conf" ]
  [ -f "$units/gotg-stream-bridge.service.d/owner.conf" ]
  [[ "$stderr" == *"gotg-stream-heartbeat.service.d/owner.conf says what gotg-stream-heartbeat.service now does itself; it can be removed"* ]]
}

@test "a drop-in naming another credential than --as is said to override it" {
  owner_api
  local units="$XDG_CONFIG_HOME/systemd/user"
  mkdir -p "$units/gotg-stream-bridge.service.d"
  printf '[Service]\nEnvironment=GOTG_API_FILE=/elsewhere.json\n' >"$units/gotg-stream-bridge.service.d/owner.conf"
  gotg stream host --name desktop --as "$OWNER_API"
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"owner.conf sets GOTG_API_FILE=/elsewhere.json, which overrides $OWNER_API for gotg-stream-bridge.service"* ]]
}

@test "--as default goes back to api.json, and a bad --as file is refused before anything starts" {
  owner_api
  gotg stream host --name desktop --as "$TEST_TMP/missing.json"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"no such file"*"gotg login --claim"* ]]
  chmod 644 "$OWNER_API"
  gotg stream host --name desktop --as "$OWNER_API"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"chmod 600"* ]]
  [ ! -e "$TEST_TMP/systemctl.log" ] || ! grep -q "enable" "$TEST_TMP/systemctl.log"
  chmod 600 "$OWNER_API"
  gotg stream host --name desktop --as "$OWNER_API"
  gotg stream host --as default
  [ "$status" -eq 0 ]
  ! grep -q GOTG_API_FILE "$XDG_CONFIG_HOME/systemd/user/gotg-stream-heartbeat.service"
  [ "$(names_for "$DAN_TOKEN")" = '["desktop"]' ]
  # Not left listed under the owner it had.
  [ "$(names_for "$OWNER_TOKEN")" = '[]' ]
}

@test "stream stop takes the host off its owner's list" {
  owner_api
  gotg stream host --name desktop --as "$OWNER_API"
  gotg stream stop
  [ "$status" -eq 0 ]
  [ "$(names_for "$OWNER_TOKEN")" = '[]' ]
  [ ! -e "$GOTG_CONFIG_DIR/stream-owner.json" ]
  [ -f "$OWNER_API" ]
}

# --- the stream's own screen (docs/streaming-per-game.md, §1) -----------------

# A sway that keeps its outputs in a file: DP-1 at the desk, focused, and
# headless outputs numbered from 3, so a name assumed rather than read back
# fails. NO_HEADLESS=1: create_output fails.
fake_sway() {
  export SWAY_DIR="$TEST_TMP/sway"
  mkdir -p "$SWAY_DIR"
  echo '[{"name": "DP-1", "active": true, "focused": true}]' >"$SWAY_DIR/outputs.json"
  echo 3 >"$SWAY_DIR/next"
  # A literal bash: the nix build sandbox has no /usr/bin/env.
  printf '#!%s\n' "$(command -v bash)" >"$GOTG_SWAYMSG"
  cat >>"$GOTG_SWAYMSG" <<'EOF'
echo "$*" >>"$SWAY_DIR/log"
st="$SWAY_DIR/outputs.json"
set_active() { jq --arg n "$1" --argjson a "$2" 'map(if .name == $n then .active = $a else . end)' "$st" >"$st.new" && mv "$st.new" "$st"; }
case "$*" in
  "-t get_outputs -r") cat "$st" ;;
  "-q create_output")
    [ -z "${NO_HEADLESS:-}" ] || exit 1
    n="$(cat "$SWAY_DIR/next")"; echo $((n + 1)) >"$SWAY_DIR/next"
    jq --arg n "HEADLESS-$n" '. + [{name: $n, active: false, focused: false}]' "$st" >"$st.new" && mv "$st.new" "$st" ;;
  "-q output "*" enable "*) set -- $2; set_active "$2" true ;;
  "-q output "*" disable") set -- $2; set_active "$2" false ;;
  "-q output "*" unplug")
    set -- $2
    jq --arg n "$2" 'map(select(.name != $n))' "$st" >"$st.new" && mv "$st.new" "$st" ;;
  "focus output "*) jq -e --arg n "$3" 'any(.[]; .name == $n)' "$st" >/dev/null || exit 2 ;;
esac
EOF
  chmod +x "$GOTG_SWAYMSG"
}

sway_run() { WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock gotg "$@"; }

@test "run makes the stream's headless output, born disabled away from the desk, and reads its name back" {
  fake_sway
  gotg stream host --name desk
  sway_run stream run
  [ "$status" -eq 0 ]
  [ "$(cat "$GOTG_STATE_DIR/stream-headless")" = HEADLESS-3 ]
  grep -qx 'output_name = HEADLESS-3' "$(sunshine_dir)/sunshine.conf"
  run grep -n -e 'output HEADLESS-3 disable pos 20000 0' -e create_output "$SWAY_DIR/log"
  [ "$(cut -d: -f1 <<<"${lines[0]}")" -lt "$(cut -d: -f1 <<<"${lines[1]}")" ]
  [ "$(jq -r '.[] | select(.name == "HEADLESS-3") | .active' "$SWAY_DIR/outputs.json")" = false ]
  ! grep -q focus "$SWAY_DIR/log"
  # The same sway keeps it; after a restart of sway (or a reboot) a new one is made.
  sway_run stream run
  [ "$(grep -c create_output "$SWAY_DIR/log")" = 1 ]
  echo '[{"name": "DP-1", "active": true, "focused": true}]' >"$SWAY_DIR/outputs.json"
  sway_run stream run
  [ "$(cat "$GOTG_STATE_DIR/stream-headless")" = HEADLESS-4 ]
  grep -qx 'output_name = HEADLESS-4' "$(sunshine_dir)/sunshine.conf"
}

@test "prep turns the headless output on at the client's mode; undo turns it off; the focus never moves" {
  fake_sway
  gotg stream host --name desk
  sway_run stream run
  : >"$SWAY_DIR/log"
  SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 SUNSHINE_CLIENT_FPS=60 gotg stream prep
  [ "$status" -eq 0 ]
  gotg stream undo
  run grep -E 'HEADLESS|focus' "$SWAY_DIR/log"
  [ "$output" = "$(printf '%s\n' '-q output HEADLESS-3 enable mode 1280x800@60Hz pos 20000 0' \
    '-q output HEADLESS-3 disable')" ]
}

@test "a backend still capturing a monitor from before --output retired is refused, never streamed" {
  # 2026-12-18: two monitors off, stream-host.json still naming DP-3; Sunshine
  # took monitor 0, the owner's main screen.
  fake_sway
  gotg stream host --name desk
  sway_run stream run
  sed -i 's/^output_name = .*/output_name = DP-1/' "$GOTG_STATE_DIR/stream-running-conf"
  gotg stream prep
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"desk cannot stream: its Sunshine captures DP-1, not a screen of its own; run: systemctl --user restart gotg-stream-backend"* ]]
  ! grep -q enable "$SWAY_DIR/log"
  run --separate-stderr "$GOTG_BIN" stream status
  [[ "$output" == *"refused    desk cannot stream: its Sunshine captures DP-1"* ]]
  # Restarted, it captures its own screen, and a ready one clears the refusal.
  sway_run stream run
  gotg stream prep
  [ "$status" -eq 0 ]
  [ ! -e "$GOTG_STATE_DIR/stream-refusal.json" ]
}

@test "no screen named on sway is refused too: Sunshine would take monitor 0" {
  fake_sway
  export NO_HEADLESS=1
  echo '[{"name": "DP-1", "active": true, "focused": false}]' >"$SWAY_DIR/outputs.json"
  gotg stream host --name desk
  sway_run stream run
  ! grep -q '^output_name' "$(sunshine_dir)/sunshine.conf"
  gotg stream prep
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"desk cannot stream: it names no screen of its own"* ]]
}

# A backend that `run` started, as the unit does, now active.
backend_running() {
  sway_run stream run
  make_stub "$GOTG_SYSTEMCTL" 'echo "$*" >>"'"$TEST_TMP"'/systemctl.log"' 'case "$*" in *is-active*) echo active ;; esac'
  : >"$TEST_TMP/systemctl.log"
}

@test "host with a new screen restarts the running backend, which reads its conf only when it starts" {
  fake_sway
  gotg stream host --name desk
  backend_running
  gotg stream host --name desk
  ! grep -q restart "$TEST_TMP/systemctl.log"
  gotg stream host --name desk --end-after 45
  [[ "$stderr" == *"restarting the backend on its new settings"* ]]
  grep -qx -- "--user restart gotg-stream-backend.service gotg-stream-heartbeat.service" "$TEST_TMP/systemctl.log"
  # With a client connected it is left alone, and says so.
  backend_running
  make_stub "$BACKEND/bin/gotg-stream-session" '[ "$1" = --list ] && echo "{\"id\": \"s1\"}"'
  gotg stream host --name desk --end-after 30
  ! grep -q restart "$TEST_TMP/systemctl.log"
  [[ "$stderr" == *"a client is connected, so the backend keeps running without its new settings"* ]]
}

@test "stream stop unplugs the headless output" {
  fake_sway
  gotg stream host --name desk
  sway_run stream run
  gotg stream stop
  [ "$status" -eq 0 ]
  grep -qx -- '-q output HEADLESS-3 unplug' "$SWAY_DIR/log"
  [ "$(jq -r '.[].name' "$SWAY_DIR/outputs.json")" = DP-1 ]
}

@test "status names the screen the running Sunshine captures, and a backend start clears an old refusal" {
  fake_sway
  gotg stream host --name desk
  sway_run stream run
  "$GOTG_SWAYMSG" -q "output HEADLESS-3 unplug"
  gotg stream prep
  [ "$status" -ne 0 ]
  # Until the backend restarts, Sunshine still captures HEADLESS-3, whatever
  # a new conf says.
  gotg stream host --name desk
  run --separate-stderr "$GOTG_BIN" stream status
  [[ "$output" == *"screen     HEADLESS-3, capture wlr"* ]]
  [[ "$output" == *"refused    desk cannot stream: its screen HEADLESS-3 is off"* ]]
  sway_run stream run
  run --separate-stderr "$GOTG_BIN" stream status
  [[ "$output" == *"screen     HEADLESS-4, capture wlr"* ]]
  [[ "$output" != *"refused    "* ]]
}

@test "the bridge's unit tells it where the host writes a refusal" {
  gotg stream host --name desk
  grep -qx "Environment=GOTG_STREAM_REFUSAL=$GOTG_STATE_DIR/stream-refusal.json" \
    "$XDG_CONFIG_HOME/systemd/user/gotg-stream-bridge.service"
}

# --- one game streamed (docs/streaming-per-game.md) ---------------------------

# pactl over a sink list and a default in files.
fake_pactl() {
  export PA_DIR="$TEST_TMP/pa"
  mkdir -p "$PA_DIR"
  printf '1\talsa_output.analog-stereo\tPipeWire\n' >"$PA_DIR/sinks"
  echo alsa_output.analog-stereo >"$PA_DIR/default"
  : >"$PA_DIR/modules"
  : >"$PA_DIR/captures"
  # A literal bash: the nix build sandbox has no /usr/bin/env.
  printf '#!%s\n' "$(command -v bash)" >"$GOTG_PACTL"
  cat >>"$GOTG_PACTL" <<'EOF'
echo "$*" >>"$PA_DIR/log"
case "$*" in
  "list short sinks") cat "$PA_DIR/sinks" ;;
  "list short modules") cat "$PA_DIR/modules" ;;
  "load-module module-null-sink "*)
    printf '9\tgotg-stream\tPipeWire\n' >>"$PA_DIR/sinks"
    printf '42\tmodule-null-sink\t%s\n' "$3" >>"$PA_DIR/modules"; echo 42 ;;
  "unload-module "*) : >"$PA_DIR/modules"; sed -i '/gotg-stream/d' "$PA_DIR/sinks" ;;
  get-default-sink) cat "$PA_DIR/default" ;;
  # PipeWire, as measured: a recording follows the default sink until it has been moved.
  "set-default-sink "*) echo "$2" >"$PA_DIR/default"
    sed -i -E "s/^([0-9]+) [^ ]+ follows$/\\1 $2.monitor follows/" "$PA_DIR/captures" ;;
  "list source-outputs")
    while read -r id source _; do
      printf 'Source Output #%s\n\tSource: %s\n\tProperties:\n\t\tapplication.name = "%s"\n\n' \
        "$id" "$source" "$([ "$id" = 7 ] && echo sunshine || echo obs)"
    done <"$PA_DIR/captures" ;;
  "move-source-output "*) sed -i -E "s/^$2 .*/$2 $3 moved/" "$PA_DIR/captures" ;;
esac
EOF
  chmod +x "$GOTG_PACTL"
}

GAME=gba/usa.donkey_kong_country

# A sway host made and run, with gamescope in its root and the game installed:
# what the owner's desktop is once `host` and the unit's `run` have been.
game_host() {
  fake_sway
  fake_pactl
  export GOTG_STREAM_DIR="$TEST_TMP/sessions" GOTG_SETSID="$TEST_TMP/setsid"
  make_stub "$GOTG_SETSID" 'exec "$@"'
  # gamescope records how it was started, then is the game until $HOLD goes.
  make_stub "$BACKEND/bin/gamescope" \
    'printf "%s\n" "$*" "PULSE_SINK=$PULSE_SINK" "GOTG_STREAM_SESSION=$GOTG_STREAM_SESSION" "XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR" "GOTG_API_FILE=${GOTG_API_FILE:-}" "GOTG_KILLSWITCH_SAVES=${GOTG_KILLSWITCH_SAVES:-}" "GOTG_KILLSWITCH_RELAY=${GOTG_KILLSWITCH_RELAY:-}" >"'"$TEST_TMP"'/gamescope.log"' \
    'while [ -n "${HOLD:-}" ] && [ -e "$HOLD" ]; do sleep 0.1; done' 'exit "${GAME_RC:-0}"'
  make_stub "$BACKEND/bin/gotg-stream-session" \
    'case "$1" in --list) for f in "$GOTG_STREAM_DIR"/*/session.json; do [ -f "$f" ] && kill -0 "$(jq -r .pid "$f")" 2>/dev/null && jq -c . "$f"; done ;; esac; true'
  mkdir -p "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country"
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  sway_run stream run
  [ "$status" -eq 0 ]
  gotg stream beat
  [ "$status" -eq 0 ]
}

hosts_v2() {
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$GOTG_SERVICE_URL/stream/hosts?game=$GAME" | jq -c '.hosts[0]'
}

request_record() {
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$GOTG_SERVICE_URL/stream/requests/$1"
}

request_is() { [ "$(request_record "$1" | jq -r .state)" = "$2" ]; }

@test "Sunshine captures the headless output, records the game's sink, and takes no keys or mouse" {
  game_host
  local conf apps
  conf="$(sunshine_dir)/sunshine.conf" apps="$(sunshine_dir)/apps.json"
  grep -qx 'output_name = HEADLESS-3' "$conf"
  grep -qx 'keyboard = disabled' "$conf"
  grep -qx 'mouse = disabled' "$conf"
  # The sink's name: Sunshine takes its monitor itself (E3).
  grep -qx 'audio_sink = gotg-stream' "$conf"
  grep -q 'load-module module-null-sink sink_name=gotg-stream' "$PA_DIR/log"
  [ "$(jq -r .env.PULSE_SINK "$apps")" = gotg-stream ]
  [ "$(jq -r '[.apps[].name] | join(",")' "$apps")" = "GOTG,GOTG game" ]
  run jq -r '.apps[1] | "\(.cmd)|\(."auto-detach")|\(."exit-timeout")|\(."prep-cmd"[0].do)|\(."prep-cmd"[0].undo)"' "$apps"
  [[ "$output" == *" stream game|false|90|"*" stream prep --game|"*" stream undo" ]]
  # A second run does not load a second sink.
  sway_run stream run
  [ "$(grep -c load-module "$PA_DIR/log")" = 1 ]
}

@test "the beat says protocol 1, the platforms, the installed games and that it is free" {
  game_host
  run hosts_v2
  [ "$(jq -r .protocol <<<"$output")" = 1 ]
  [ "$(jq -r '.platforms | index("gba") != null' <<<"$output")" = true ]
  [ "$(jq -r .busy <<<"$output")" = "" ]
  [ "$(jq -c .game <<<"$output")" = '{"installed":true,"runnable":true,"variant":"","installed_variants":[""]}' ]
}

@test "stream hosts --game answers v2 for that game and marks this machine's own host" {
  game_host
  curl -fsS -X POST -H "Authorization: Bearer stream-token" "$GOTG_SERVICE_URL/stream/hosts" \
    -d '{"name": "desk", "backend": "wolf", "address": "node3.lan", "port": 47989, "gpu": "", "capacity": 4}'
  gotg stream hosts --game "$GAME"
  [ "$status" -eq 0 ]
  [ "$(jq -r .version <<<"$output")" = 2 ]
  [ "$(jq -c '[.hosts[] | [.name, .shared, .self, .game.installed]]' <<<"$output")" = \
    '[["desk",false,true,true],["desk",true,false,false]]' ]
  gotg stream hosts --game nonsense
  [ "$status" -ne 0 ]
}

@test "without its headless output a host streams no games" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  run curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$GOTG_SERVICE_URL/stream/hosts?version=2"
  [ "$(jq -c '.hosts[0] | [.protocol, .platforms]' <<<"$output")" = '[1,[]]' ]
}

@test "prep enables the headless output at the client's mode; neither app moves the focus" {
  game_host
  gotg stream request desk "$GAME"
  : >"$SWAY_DIR/log"
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 SUNSHINE_CLIENT_FPS=60 gotg stream prep --game
  [ "$status" -eq 0 ]
  grep -qx -- '-q output HEADLESS-3 enable mode 1920x1080@60Hz pos 20000 0' "$SWAY_DIR/log"
  ! grep -q focus "$SWAY_DIR/log"
  gotg stream undo
  grep -qx -- '-q output HEADLESS-3 disable' "$SWAY_DIR/log"
  : >"$SWAY_DIR/log"
  gotg stream prep
  [ "$status" -eq 0 ]
  gotg stream undo
  ! grep -q focus "$SWAY_DIR/log"
}

@test "GOTG: the picker in gamescope on the headless output, placed by pid, off the desk's wayland" {
  game_host
  : >"$SWAY_DIR/log"
  SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 SUNSHINE_CLIENT_FPS=60 sway_run stream picker
  [ "$status" -eq 0 ]
  run cat "$TEST_TMP/gamescope.log"
  [ "${lines[0]}" = "-W 1280 -H 800 -r 60 -f -- env -u WAYLAND_DISPLAY $GOTG_STATE_DIR/stream/bin/gotg-stream-session --backend sunshine" ]
  grep -q -- '-q assign \[pid=[0-9]*\] output HEADLESS-3' "$SWAY_DIR/log"
  grep -q -- '-q for_window \[pid=[0-9]*\] fullscreen enable' "$SWAY_DIR/log"
  ! grep -q focus "$SWAY_DIR/log"
}

@test "GOTG on a host with no headless output is the bare session, as before" {
  make_stub "$BACKEND/bin/gotg-stream-session" 'echo "$*" >"'"$TEST_TMP"'/session.log"'
  gotg stream host --name desk
  WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=KDE gotg stream picker
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMP/session.log")" = "--backend sunshine" ]
  [ ! -e "$TEST_TMP/gamescope.log" ]
}

@test "prep refuses to start when the headless output cannot be enabled: Sunshine would take a desk monitor" {
  game_host
  cat >>"$GOTG_SWAYMSG" <<'EOF'
case "$*" in *enable*) exit 1 ;; esac
EOF
  gotg stream prep --game
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"desk cannot stream: sway would not turn on its screen HEADLESS-3"* ]]
}

@test "Sunshine taking the default sink is undone by the watcher, back to the desk's" {
  game_host
  gotg stream prep --game
  [ "$(cat "$GOTG_STATE_DIR/stream-sink-before")" = alsa_output.analog-stereo ]
  echo sink-sunshine-stereo >"$PA_DIR/default"
  start_watcher
  sunshine_says "Setting default sink to: [sink-sunshine-stereo]"
  wait_for 5 grep -qx alsa_output.analog-stereo "$PA_DIR/default"
  stop_watcher
}

@test "stream request, then GOTG game: the game in gamescope on the headless output, until it exits" {
  game_host
  gotg stream request desk "$GAME"
  [ "$status" -eq 0 ]
  local id="$output"
  [[ "$id" =~ ^[0-9a-f]{16}$ ]]
  [[ "$stderr" == *'moonlight stream 192.168.0.42:47989 "GOTG game"'* ]]
  : >"$SWAY_DIR/log"
  SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 SUNSHINE_CLIENT_FPS=60 sway_run stream game
  [ "$status" -eq 0 ]
  run cat "$TEST_TMP/gamescope.log"
  [[ "${lines[0]}" == "-W 1280 -H 800 -w 1200 -h 800 -S fit -r 60 -f -- "*"/gotg play $GAME --plain" ]]
  [ "${lines[1]}" = PULSE_SINK=gotg-stream ]
  [ "${lines[2]}" = "GOTG_STREAM_SESSION=g$id" ]
  [ "${lines[3]}" = "XDG_RUNTIME_DIR=$GOTG_STREAM_DIR/g$id/runtime" ]
  # The session pushes the saves, not a kill switch in a closing compositor.
  [ "${lines[5]}" = "GOTG_KILLSWITCH_SAVES=0" ]
  # No overlay on the host: the client draws the only one (docs/stream-controllers.md).
  [ "${lines[6]}" = "GOTG_KILLSWITCH_RELAY=1" ]
  # Placed by pid, never by focus.
  grep -q -- '-q assign \[pid=[0-9]*\] output HEADLESS-3' "$SWAY_DIR/log"
  grep -q -- '-q for_window \[pid=[0-9]*\] fullscreen enable' "$SWAY_DIR/log"
  ! grep -q focus "$SWAY_DIR/log"
  run request_record "$id"
  [[ "$(jq -r '"\(.state) \(.reason)"' <<<"$output")" == "ended the game exited; saves "* ]]
  [ ! -e "$GOTG_STREAM_DIR/g$id" ]
}

@test "a streamed game's saves really go up, and the request says pushed" {
  # Every other test here matches "saves " alone, which "saves not pushed: …" passes too.
  game_host
  export GOTG_ENV_DIR="$TEST_TMP/env" GOTG_DATA="$TEST_TMP/data"
  mkdir -p "$GOTG_ENV_DIR" "$GOTG_DATA"
  : >"$GOTG_ENV_DIR/gba.nix"
  echo '{}' >"$GOTG_DATA/overrides.json"
  add_game gba usa.donkey_kong_country.gba "rom" "Donkey Kong Country"
  fake_env env-gba '["saves/**"]'
  mkdir -p "$GOTG_ENV_STATE_DIR/env-gba/saves"
  printf 'level 3' >"$GOTG_ENV_STATE_DIR/env-gba/saves/dkc.sav"
  # The catalog cached from the service: the fake library's nix has none to give.
  GOTG_LIBRARY="" "$GOTG_BIN" refresh >/dev/null 2>&1
  gotg stream request desk "$GAME"
  [ "$status" -eq 0 ]
  local id="$output"
  sway_run stream game
  [ "$status" -eq 0 ]
  [ "$(request_record "$id" | jq -r .reason)" = "the game exited; saves pushed as dan" ]
  gotg saves status env-gba
  [[ "$output" != *"nothing pushed yet"* ]]
}

@test "a variant and a version reach gotg play" {
  game_host
  mkdir -p "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country.hd"
  gotg stream request desk "$GAME" hd --version 1.1
  sway_run stream game
  [ "$status" -eq 0 ]
  [[ "$(head -n1 "$TEST_TMP/gamescope.log")" == *"/gotg play $GAME hd --version 1.1" ]]
}

# hd answers to "remaster" (<id>.json "names"), as SM64's pc answers to native.
renamed_env() {
  export GOTG_ENV_DIR="$TEST_TMP/env"
  mkdir -p "$GOTG_ENV_DIR/games/gba"
  : >"$GOTG_ENV_DIR/gba.nix"
  : >"$GOTG_ENV_DIR/games/gba/usa.donkey_kong_country.hd.nix"
  echo '{"names": {"hd": "remaster"}}' >"$GOTG_ENV_DIR/games/gba/usa.donkey_kong_country.json"
}

@test "a variant's new name is sent as its file's name, which an older host knows" {
  renamed_env
  game_host
  mkdir -p "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country.hd"
  gotg stream request desk "$GAME" remaster
  [ "$status" -eq 0 ]
  [ "$(request_record "$output" | jq -r .variant)" = hd ]
  sway_run stream game
  [ "$status" -eq 0 ]
  [[ "$(head -n1 "$TEST_TMP/gamescope.log")" == *"/gotg play $GAME hd" ]]
}

@test "a host takes a request in a variant's new name as its file's name" {
  renamed_env
  game_host
  mkdir -p "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country.hd"
  # As a newer client would send it, past the resolving above.
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/requests" \
    -d "{\"host\": \"desk\", \"game\": \"$GAME\", \"variant\": \"remaster\", \"client\": \"t\"}" >/dev/null
  sway_run stream game
  [ "$status" -eq 0 ]
  [[ "$(head -n1 "$TEST_TMP/gamescope.log")" == *"/gotg play $GAME hd" ]]
}

@test "while a game streams the host says it is busy; closing the stream ends it by its kill switch" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  gotg stream beat
  [ "$(hosts_v2 | jq -r .busy)" = "streaming $GAME" ]
  # The game's kill switch: on SIGUSR1 it ends the game, as the menu's Exit does.
  bash -c 'trap "echo usr1 >>'"$TEST_TMP"'/ks.log; rm -f '"$HOLD"'; exit 0" USR1; while :; do sleep 0.1; done' &
  local ks=$!
  mkdir -p "$GOTG_PROC/$ks"
  printf '/nix/store/x-gotg-killswitch/bin/gotg-killswitch\0--pid\0%s\0' 1 >"$GOTG_PROC/$ks/cmdline"
  printf 'GOTG_STREAM_SESSION=g%s\0' "$id" >"$GOTG_PROC/$ks/environ"
  kill -TERM "$game_pid"
  wait_for 15 gone "$game_pid"
  [ "$(cat "$TEST_TMP/ks.log")" = usr1 ]
  run request_record "$id"
  [[ "$(jq -r '"\(.state) \(.reason)"' <<<"$output")" == "ended the stream was closed; saves "* ]]
  gotg stream beat
  [ "$(hosts_v2 | jq -r .busy)" = "" ]
}

# A game built here only as its mods (GTA VI's larp and vodka on the desktop).
mods_only_host() {
  game_host
  rm -rf "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country"
  mkdir -p "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country."{larp,vodka}
  touch "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country.vodka.by"
  gotg stream beat
  [ "$status" -eq 0 ]
}

on_desk() {
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" \
    "$GOTG_SERVICE_URL/stream/hosts?game=$GAME${1:+&variant=$1}" | jq -c '.hosts[0].game | [.installed, .installed_variants]'
}

@test "a game built only as its mods is advertised per build, never as the plain game" {
  mods_only_host
  [ "$(on_desk)" = '[false,["larp","vodka"]]' ]
  [ "$(on_desk vodka)" = '[true,["larp","vodka"]]' ]
  gotg stream hosts --game "$GAME" --variant larp
  [ "$status" -eq 0 ]
  [ "$(jq -c '.hosts[0].game.installed' <<<"$output")" = true ]
  gotg stream hosts --variant larp
  [ "$status" -ne 0 ]
}

@test "a mod-only game: a no-variant request is refused as advertised, the mod's request plays it" {
  mods_only_host
  # The website before this: "desk will not play ...: not installed on desk", though it said installed.
  gotg stream request desk "$GAME"
  local id="$output"
  sway_run stream prep --game
  [ "$status" -ne 0 ]
  request_says "$id" "refused not installed on desk; built there: larp, vodka"
  gotg stream request desk "$GAME" vodka
  id="$output"
  sway_run stream game
  [ "$status" -eq 0 ]
  [[ "$(head -n1 "$TEST_TMP/gamescope.log")" == *"/gotg play $GAME vodka" ]]
  request_is "$id" ended
}

@test "a mod-only game: the plain game is installs first, and the install builds that build" {
  mods_only_host
  fake_installer
  export GOTG_STREAM_INSTALL_EVERY=0
  local id
  id="$(ask_install "$GAME")"
  gotg stream inbox
  [ "$status" -eq 0 ]
  wait_for 10 request_is "$id" ended
  grep -qx "install $GAME --plain GOTG_PROGRESS_LINES=1 GOTG_API_FILE=" "$TEST_TMP/install.log"
  [ "$(on_desk)" = '[true,["","larp","vodka"]]' ]
}

@test "a game not installed here, or a desk that is playing or locked, is refused with the reason" {
  game_host
  gotg stream request desk gba/usa.metroid_fusion
  local id="$output"
  sway_run stream game
  [ "$status" -ne 0 ]
  [ "$(request_record "$id" | jq -r '"\(.state) \(.reason)"')" = "refused not installed on desk" ]
  [ ! -e "$TEST_TMP/gamescope.log" ]
  # A game somebody plays at the desk: its kill switch has no stream session.
  sleep 300 &
  local desk=$!
  mkdir -p "$GOTG_PROC/$desk"
  printf '/nix/store/x-gotg-killswitch/bin/gotg-killswitch\0' >"$GOTG_PROC/$desk/cmdline"
  printf 'HOME=/h\0' >"$GOTG_PROC/$desk/environ"
  gotg stream beat
  [ "$(hosts_v2 | jq -r .busy)" = "playing locally" ]
  kill "$desk"
  rm -rf "${GOTG_PROC:?}/$desk"
  mkdir -p "$GOTG_PROC/77"
  echo swaylock >"$GOTG_PROC/77/comm"
  gotg stream beat
  [ "$(hosts_v2 | jq -r .busy)" = "locked" ]
  run curl -sS -H "Authorization: Bearer $DAN_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/requests" \
    -d "{\"host\": \"desk\", \"game\": \"$GAME\", \"client\": \"deck\"}"
  [[ "$output" == *"desk is busy: locked"* ]]
}

@test "GOTG game with no request waiting is refused at prep, in a sentence the bridge gives the browser" {
  game_host
  sway_run stream prep --game
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"desk has no game waiting: pick one on your device first"* ]]
  [ "$(jq -r .reason "$GOTG_STATE_DIR/stream-refusal.json")" = "desk has no game waiting: pick one on your device first" ]
  sway_run stream game
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"pick a game on your device"* ]]
  [ ! -e "$TEST_TMP/gamescope.log" ]
  # A prep that claims one clears the refusal.
  gotg stream request desk "$GAME"
  sway_run stream prep --game
  [ "$status" -eq 0 ]
  [ ! -e "$GOTG_STATE_DIR/stream-refusal.json" ]
}

@test "a PIN through the host's inbox pairs the waiting Moonlight, and is never printed" {
  fake_sunshine_api
  game_host
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/hosts/desk/pair" \
    -d '{"pin": "1234", "client": "steamdeck"}' >/dev/null
  export PENDING='{"pairings": [{"id": "0123456789abcdef0123456789abcdef", "name": "steamdeck"}]}'
  gotg stream inbox
  [ "$status" -eq 0 ]
  grep -q 'POST https://127.0.0.1:47990/api/pin .*"pin":"1234"' "$TEST_TMP/api.log"
  [[ "$stderr" == *"steamdeck is paired with this host"* ]]
  [[ "$output$stderr" != *1234* ]]
  # Delivered once.
  : >"$TEST_TMP/api.log"
  gotg stream inbox
  [ ! -s "$TEST_TMP/api.log" ]
}

# `gotg install` as the host's worker runs it: progress lines, then the game's
# root, unless INSTALL_RC says it fails; it waits while $HOLD exists.
fake_installer() {
  make_stub "$GOTG_APP_ROOT/bin/gotg" 't="'"$TEST_TMP"'"' \
    '[ "$1" = install ] || exit 64' \
    'echo "$* GOTG_PROGRESS_LINES=$GOTG_PROGRESS_LINES GOTG_API_FILE=${GOTG_API_FILE:-}" >>"$t/install.log"' \
    'printf "stage\tbuild\t3\t12\tthe emulator\n" >&2' \
    'while [ -n "${HOLD:-}" ] && [ -e "$HOLD" ]; do sleep 0.1; done' \
    'printf "progress\t50\t100\t10\tthe game\n" >&2' \
    'if [ -n "${INSTALL_RC:-}" ]; then echo "error: no such game in the catalog" >&2; exit "$INSTALL_RC"; fi' \
    'g="${2%%/*}.${2#*/}"; v="${3:-}"; [ "$v" != --plain ] || v=' \
    'mkdir -p "$GOTG_STATE_DIR/games/$g${v:+.$v}"'
}

ask_install() {
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/requests" \
    -d "{\"host\": \"desk\", \"game\": \"$1\", \"client\": \"deck\", \"install\": true}" | jq -r .id
}

request_says() { [ "$(request_record "$1" | jq -r '"\(.state) \(.reason)"')" = "$2" ]; }

metroid_on_desk() {
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" \
    "$GOTG_SERVICE_URL/stream/hosts?game=gba/usa.metroid_fusion" | jq -c '.hosts[0].game | {installed, runnable}'
}

@test "an install sent to the inbox is installed as the desk's login, and the games go up before it says so" {
  game_host
  fake_installer
  export GOTG_STREAM_INSTALL_EVERY=0 HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  [ "$(metroid_on_desk)" = '{"installed":false,"runnable":true}' ]
  local id
  id="$(ask_install gba/usa.metroid_fusion)"
  gotg stream inbox
  [ "$status" -eq 0 ]
  wait_for 10 request_says "$id" "claimed building the emulator · 3 of 12"
  rm "$HOLD"
  wait_for 10 request_is "$id" ended
  request_says "$id" "ended installed on desk"
  [ "$(metroid_on_desk)" = '{"installed":true,"runnable":true}' ]
  # The desk's own login installs, not the owner's file the inbox reads with.
  grep -qx 'install gba/usa.metroid_fusion --plain GOTG_PROGRESS_LINES=1 GOTG_API_FILE=' "$TEST_TMP/install.log"
  [ ! -e "$GOTG_STATE_DIR/stream-installs/gba.usa.metroid_fusion.pid" ]
}

@test "on a host --as another user, the heartbeat's inbox still installs as the desk's login" {
  # The heartbeat's unit sets GOTG_API_FILE to the owner's file; the install took it for the desk's.
  owner_api
  game_host
  gotg stream host --name desk --as "$OWNER_API"
  [ "$status" -eq 0 ]
  fake_installer
  export GOTG_STREAM_INSTALL_EVERY=0
  local id
  id="$(curl -fsS -H "Authorization: Bearer $OWNER_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/requests" \
    -d '{"host": "desk", "game": "gba/usa.metroid_fusion", "client": "deck", "install": true}' | jq -r .id)"
  run --separate-stderr env GOTG_API_FILE="$OWNER_API" "$GOTG_BIN" stream inbox
  [ "$status" -eq 0 ]
  wait_for 10 grep -q '^install gba/usa.metroid_fusion ' "$TEST_TMP/install.log"
  grep -qx 'install gba/usa.metroid_fusion --plain GOTG_PROGRESS_LINES=1 GOTG_API_FILE=' "$TEST_TMP/install.log"
  wait_for 10 eval '[ "$(curl -fsS -H "Authorization: Bearer $OWNER_TOKEN" "$GOTG_SERVICE_URL/stream/requests/'"$id"'" | jq -r .state)" = ended ]'
}

# <pid> and everything under it, parent first, as a cgroup's kill leaves no
# parent to see its child die; read off /proc (the check has no procps).
kill_tree() {
  local stat children=() child
  for stat in /proc/[0-9]*/stat; do
    child="$(awk -v p="$1" '{ sub(/.*\) /, ""); if ($2 == p) print FILENAME }' "$stat" 2>/dev/null)" || continue
    [[ -z "$child" ]] || { child="${child%/stat}"; children+=("${child##*/}"); }
  done
  kill -KILL "$1" 2>/dev/null || true
  for child in ${children[@]+"${children[@]}"}; do kill_tree "$child"; done
}

@test "an install cut off with the heartbeat is refused at the next beat, not left claimed" {
  game_host
  fake_installer
  export GOTG_STREAM_INSTALL_EVERY=0 HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  local id job
  id="$(ask_install gba/usa.metroid_fusion)"
  gotg stream inbox
  wait_for 10 request_says "$id" "claimed building the emulator · 3 of 12"
  # The unit stopped: its cgroup, the install job and all under it.
  job="$(cat "$GOTG_STATE_DIR/stream-installs/gba.usa.metroid_fusion.pid")"
  kill_tree "$job"
  wait_for 5 eval '! kill -0 '"$job"' 2>/dev/null'
  gotg stream beat
  [ "$status" -eq 0 ]
  request_says "$id" "refused the install on desk was cut off (its host restarted); ask again"
  [ ! -e "$GOTG_STATE_DIR/stream-installs/gba.usa.metroid_fusion.ids" ]
}

@test "a second request for a game installing joins it, and both hear the end" {
  game_host
  fake_installer
  export GOTG_STREAM_INSTALL_EVERY=0 HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  local one two
  one="$(ask_install gba/usa.metroid_fusion)"
  gotg stream inbox
  two="$(ask_install gba/usa.metroid_fusion)"
  gotg stream inbox
  [[ "$stderr" == *"joins the install"* ]]
  rm "$HOLD"
  wait_for 10 request_is "$one" ended
  wait_for 10 request_is "$two" ended
  [ "$(wc -l <"$TEST_TMP/install.log")" = 1 ]
}

@test "a failed install is refused with what the installer said last" {
  game_host
  fake_installer
  export INSTALL_RC=1
  local id
  id="$(ask_install gba/usa.metroid_fusion)"
  gotg stream inbox
  wait_for 10 request_is "$id" refused
  request_says "$id" "refused did not install gba/usa.metroid_fusion: error: no such game in the catalog"
  [ "$(metroid_on_desk)" = '{"installed":false,"runnable":true}' ]
}

@test "installs of two games run one after the other" {
  game_host
  fake_installer
  export GOTG_STREAM_INSTALL_EVERY=0 HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  local one two
  one="$(ask_install gba/usa.metroid_fusion)"
  two="$(ask_install gba/usa.golden_sun)"
  gotg stream inbox
  wait_for 10 request_says "$two" "claimed waiting for another install on desk to finish"
  [ "$(wc -l <"$TEST_TMP/install.log")" = 1 ]
  rm "$HOLD"
  wait_for 10 request_is "$one" ended
  wait_for 10 request_is "$two" ended
  [ "$(wc -l <"$TEST_TMP/install.log")" = 2 ]
}

@test "stream request --install asks for an install, and --state reads the request back" {
  game_host
  gotg stream request desk gba/usa.metroid_fusion --install
  [ "$status" -eq 0 ]
  local id="$output"
  [[ "$stderr" == *"asked desk to install gba/usa.metroid_fusion"* ]]
  gotg stream request --state "$id"
  [ "$status" -eq 0 ]
  [ "$(jq -r '"\(.state) \(.install) \(.game)"' <<<"$output")" = "pending true gba/usa.metroid_fusion" ]
  gotg stream request --state nonsense
  [ "$status" -ne 0 ]
}

@test "stream request --follow prints the request's states until it ends" {
  game_host
  GOTG_STREAM_FOLLOW_EVERY=0.2 "$GOTG_BIN" stream request desk "$GAME" --follow >"$TEST_TMP/req.out" 2>"$TEST_TMP/req.err" &
  local req=$!
  wait_for 10 test -s "$TEST_TMP/req.out"
  sway_run stream game
  wait_for 10 gone "$req"
  grep -q '^pending$' "$TEST_TMP/req.err"
  grep -q '^ended: the game exited; saves ' "$TEST_TMP/req.err"
}

@test "stream request to a host that streams no games says why" {
  gotg stream host --name desk
  gotg stream request desk "$GAME"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"desk does not run gba"* ]]
}

@test "stream stop unplugs the headless output and unloads the sink" {
  game_host
  gotg stream stop
  [ "$status" -eq 0 ]
  grep -qx -- '-q output HEADLESS-3 unplug' "$SWAY_DIR/log"
  grep -qx 'unload-module 42' "$PA_DIR/log"
  [ ! -e "$GOTG_STATE_DIR/stream-headless" ]
}

# A HarbourMasters port's launcher, as the library builds it: the first-run
# handover to the port's own dialog, and the stamp its archive must carry.
harkinian_game() {
  local lattr=n64.usa.legend_of_zelda_majoras_mask env="$TEST_TMP/env-mm"
  mkdir -p "$GOTG_STATE_DIR/games/$lattr/share/gotg" "$env/bin"
  jq -n --arg env "$env" '{attr: "env-n64-usa-legend_of_zelda_majoras_mask", env: $env}' \
    >"$GOTG_STATE_DIR/games/$lattr/share/gotg/spec.json"
  printf '%s\n' 'if [ "$(cat "$harkinian_stamp" 2>/dev/null)" != "5.0.0" ]; then' \
    '  cp -f "$target" "$harkinian_data/gotg-extract.z64"' 'fi' >"$env/bin/gotg-play"
}

mm_on_desk() {
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" \
    "$GOTG_SERVICE_URL/stream/hosts?game=n64/usa.legend_of_zelda_majoras_mask" | jq -c '.hosts[0].game | {installed, runnable}'
}

@test "a game whose assets wait on a first-run dialog is not offered, and a request for it is refused" {
  harkinian_game
  game_host
  [ "$(mm_on_desk)" = '{"installed":false,"runnable":true}' ]
  # Asked for all the same (a picker with an older list): refused, not started.
  local id
  id="$(curl -fsS -H "Authorization: Bearer $DAN_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/requests" \
    -d '{"host": "desk", "game": "n64/usa.legend_of_zelda_majoras_mask", "client": "deck"}' | jq -r .id)"
  sway_run stream game
  [ "$status" -ne 0 ]
  [ "$(request_record "$id" | jq -r .reason)" = "needs a first run at desk: play it there once to extract its assets" ]
  [ ! -e "$TEST_TMP/gamescope.log" ]
  # Extracted at the desk, but by another version of the port: still not.
  local data="$GOTG_STATE_DIR/env/env-n64-usa-legend_of_zelda_majoras_mask/data/2ship"
  mkdir -p "$data"
  touch "$data/mm.o2r"
  printf 4.0.2 >"$data/.gotg-archive-version"
  gotg stream beat
  [ "$(mm_on_desk)" = '{"installed":false,"runnable":true}' ]
  printf 5.0.0 >"$data/.gotg-archive-version"
  gotg stream beat
  [ "$(mm_on_desk)" = '{"installed":true,"runnable":true}' ]
}

# --- the owner's registry, the desk's own login --------------------------------------

@test "a host registered --as its owner claims the owner's request, and plays as the desk's login" {
  owner_api
  game_host
  gotg stream host --name desk --as "$OWNER_API"
  [ "$status" -eq 0 ]
  gotg stream beat
  # The owner (web) asks, from the website or a terminal signed in as them.
  run --separate-stderr env GOTG_API_FILE="$OWNER_API" "$GOTG_BIN" stream request desk "$GAME"
  [ "$status" -eq 0 ]
  local id="$output"
  sway_run stream prep --game
  [ "$status" -eq 0 ]
  sway_run stream game
  [ "$status" -eq 0 ]
  # gotg play saw no owner credential: the game and its saves are the desk's login's.
  [ "$(sed -n 5p "$TEST_TMP/gamescope.log")" = "GOTG_API_FILE=" ]
  run curl -fsS -H "Authorization: Bearer $OWNER_TOKEN" "$GOTG_SERVICE_URL/stream/requests/$id"
  [[ "$(jq -r '"\(.state) \(.reason)"' <<<"$output")" == "ended the game exited; saves "* ]]
}

@test "a host that is its login's own claims and plays with the same credential" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  sway_run stream prep --game
  [ "$status" -eq 0 ]
  [ "$(jq -r .id "$GOTG_STATE_DIR/stream-game-claimed.json")" = "$id" ]
  sway_run stream game
  [ "$status" -eq 0 ]
  [ ! -e "$GOTG_STATE_DIR/stream-game-claimed.json" ]
  request_is "$id" ended
}

@test "a request for a game not installed is refused at prep with the reason, for the browser" {
  game_host
  gotg stream request desk gba/usa.metroid_fusion
  local id="$output"
  sway_run stream prep --game
  [ "$status" -ne 0 ]
  [ "$(jq -r .reason "$GOTG_STATE_DIR/stream-refusal.json")" = "desk will not play gba/usa.metroid_fusion: not installed on desk" ]
  [ "$(request_record "$id" | jq -r '"\(.state) \(.reason)"')" = "refused not installed on desk" ]
}

@test "Sunshine setting audio_sink as the default is undone too, and the desk's sink is saved when it starts" {
  game_host
  [ "$(cat "$GOTG_STATE_DIR/stream-sink-before")" = alsa_output.analog-stereo ]
  echo gotg-stream >"$PA_DIR/default"
  start_watcher
  sunshine_says "Setting default sink to: [gotg-stream]"
  wait_for 5 grep -qx alsa_output.analog-stereo "$PA_DIR/default"
  stop_watcher
  grep -q "gave the desk its sound back" "$TEST_TMP/watch.err"
}

@test "the stream's recording stays on the stream sink's monitor when the desk gets its default sink back" {
  game_host
  echo gotg-stream >"$PA_DIR/default"
  # Sunshine's recording, and somebody else's of the desk.
  printf '7 gotg-stream.monitor follows\n8 alsa_output.analog-stereo.monitor follows\n' >"$PA_DIR/captures"
  start_watcher
  sunshine_says "Setting default sink to: [gotg-stream]"
  wait_for 5 grep -qx '7 gotg-stream.monitor moved' "$PA_DIR/captures"
  stop_watcher
  grep -qx alsa_output.analog-stereo "$PA_DIR/default"
  grep -qx '8 alsa_output.analog-stereo.monitor follows' "$PA_DIR/captures"
  # Moonlight asks for no sound at the host: Sunshine's own sink is the default, audio_sink still recorded.
  sed -i 's/^7 .*/7 alsa_output.analog-stereo.monitor follows/' "$PA_DIR/captures"
  start_watcher
  sunshine_says "Setting default sink to: [sink-sunshine-stereo]"
  wait_for 5 grep -qx '7 gotg-stream.monitor moved' "$PA_DIR/captures"
  stop_watcher
  # Sunshine putting the desk's sink back at the end pins nothing to the desk.
  start_watcher
  : >"$PA_DIR/log"
  sunshine_says "Setting default sink to: [alsa_output.analog-stereo]"
  # Both passes of the restore have asked for the default.
  wait_for 5 eval '[ "$(grep -c get-default-sink "$PA_DIR/log")" -ge 2 ]'
  stop_watcher
  ! grep -q 'move-source-output 7 alsa' "$PA_DIR/log"
}

@test "host keeps a backend root that has gamescope and pactl over an older library's without them" {
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" != *"older than this command"* ]]
  mkdir -p "$TEST_TMP/backend-old/bin"
  make_stub "$TEST_TMP/backend-old/bin/sunshine" 'true'
  make_stub "$GOTG_NIX" 'echo "$*" >>"'"$TEST_TMP"'/nix.log"' \
    'while [ $# -gt 0 ]; do [ "$1" = -o ] && ln -sfn "'"$TEST_TMP"'/backend-old" "$2"; shift; done'
  gotg stream host --name desk
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"without gamescope pactl: its gotg is older than this command; kept the backend already at $GOTG_STATE_DIR/stream (bring the library up: gotg update)"* ]]
  [ "$(readlink "$GOTG_STATE_DIR/stream")" = "$BACKEND" ]
  [ ! -e "$GOTG_STATE_DIR/stream.new" ]
  # With no root yet, the old one is installed, and said to stream no games.
  gotg stream stop
  rm -f "$GOTG_STATE_DIR/stream"
  gotg stream host --name desk
  [ "$(readlink "$GOTG_STATE_DIR/stream")" = "$TEST_TMP/backend-old" ]
  [[ "$stderr" == *"no game can be streamed from here until: gotg update"* ]]
}

@test "a closed stream stops a game that ignores its kill switch within seconds, then pushes and says so" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export HOLD="$TEST_TMP/hold" GOTG_STREAM_GAME_GRACE=1
  touch "$HOLD"
  # gamescope, which nothing but a signal ends, as undo's sweep sees it in /proc.
  make_stub "$BACKEND/bin/gamescope" 'mkdir -p "$GOTG_PROC/$$"' \
    'printf "GOTG_STREAM_SESSION=%s\0" "$GOTG_STREAM_SESSION" >"$GOTG_PROC/$$/environ"' \
    'printf "gamescope\0" >"$GOTG_PROC/$$/cmdline"' 'while :; do sleep 0.1; done'
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  kill -TERM "$game_pid"
  wait_for 15 gone "$game_pid"
  # The log line shows the 1 s grace was the one used; a clock bound measured the load.
  grep -q "still running after 1s: .*; stopping gamescope" "$TEST_TMP/game.err"
  grep -q "g$id: saves " "$TEST_TMP/game.err"
  [[ "$(request_record "$id" | jq -r .reason)" == "the stream was closed; saves "* ]]
}

@test "status names the game a session streams, and says it is ending once its time is up" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>/dev/null &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  local now
  now="$(date +%s)"
  jq -n --arg s "$((now - 40))" --arg e "$((now - 10))" '{clients: 0, since: $s, end_at: $e}' >"$GOTG_STATE_DIR/stream-clients.json"
  run --separate-stderr "$GOTG_BIN" stream status
  [[ "$output" == *"app        g$id, the game $GAME, no client for 4"?"s; ending"* ]]
  rm -f "$HOLD"
  wait_for 15 gone "$game_pid"
}

@test "a game nobody watches ends after a few seconds, not the picker's --end-after" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export HOLD="$TEST_TMP/hold" GOTG_STREAM_GAME_END_AFTER=1
  touch "$HOLD"
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>/dev/null &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  [ "$(jq -r .end_after "$GOTG_CONFIG_DIR/stream-host.json")" = 30 ]
  # The game's kill switch, which ends it as the menu's Exit does.
  bash -c 'trap "rm -f '"$HOLD"'; exit 0" USR1; while :; do sleep 0.1; done' &
  local ks=$!
  mkdir -p "$GOTG_PROC/$ks"
  printf '/nix/store/x-gotg-killswitch/bin/gotg-killswitch\0--pid\0%s\0' 1 >"$GOTG_PROC/$ks/cmdline"
  printf 'GOTG_STREAM_SESSION=g%s\0' "$id" >"$GOTG_PROC/$ks/environ"
  start_watcher
  sunshine_says "CLIENT CONNECTED"
  sunshine_says "CLIENT DISCONNECTED"
  wait_for 15 gone "$game_pid"
  stop_watcher
  [[ "$(request_record "$id" | jq -r .reason)" == "the stream was closed; saves "* ]]
}

# --- what a streamed game's session says --------------------------------------------

@test "a game is letterboxed to its console's shape inside the client's window" {
  load_client_libs
  [ "$(stream_game_inner 1280 904 gba)" = "1280 852" ]
  [ "$(stream_game_inner 1280 800 gba)" = "1200 800" ]
  [ "$(stream_game_inner 1920 1080 snes)" = "1440 1080" ]
  [ "$(stream_game_inner 1920 1080 switch)" = "1920 1080" ]
  [ -z "$(stream_game_inner 1920 1080 somethingnew)" ]
}

@test "the session log says whom the game was claimed for, as whom its saves sync, and what the push did" {
  owner_api
  game_host
  gotg stream host --name desk --as "$OWNER_API"
  gotg stream beat
  run --separate-stderr env GOTG_API_FILE="$OWNER_API" "$GOTG_BIN" stream request desk "$GAME"
  local id="$output"
  sway_run stream prep --game
  sway_run stream game
  [ "$status" -eq 0 ]
  local log="$GOTG_STATE_DIR/stream-game.log"
  grep -qx "g$id: claimed for web; the game and its saves sync as dan ($GOTG_CONFIG_DIR/api.json)" "$log"
  grep -q "^g$id: saves " "$log"
  grep -q "^  push: " "$log"
  run --separate-stderr "$GOTG_BIN" stream status
  [[ "$output" == *"saves      g$id: saves "*"($log)"* ]]
}

# A kill switch for session <sid> watching <game pid>: on SIGUSR1 it runs <action>.
fake_killswitch() {
  bash -c 'trap "'"$3"'; exit 0" USR1; while :; do sleep 0.1; done' &
  KS_FAKE=$!
  mkdir -p "$GOTG_PROC/$KS_FAKE"
  printf '/nix/store/x-gotg-killswitch/libexec/gotg-killswitch\0--pid\0%s\0' "$2" >"$GOTG_PROC/$KS_FAKE/cmdline"
  printf 'GOTG_STREAM_SESSION=%s\0' "$1" >"$GOTG_PROC/$KS_FAKE/environ"
}

# A kill switch in the real /proc watching <game pid>, its session from the
# caller's environment; KS_REAL is its pid. Waited for by the file it writes
# once its USR1 trap is set: before the exec, bash -c's script names
# gotg-killswitch too, and a close then found no kill switch at all.
real_killswitch() {
  local ready="$TEST_TMP/ks.ready"
  rm -f "$ready"
  READY="$ready" bash -c 'exec -a /x/libexec/gotg-killswitch bash -c "trap \"exit 0\" USR1; : >\"\$READY\"; while :; do sleep 0.1; done" _ --pid "$1"' _ "$1" &
  KS_REAL=$!
  wait_for 10 test -e "$ready"
}

@test "a closed stream says whether the kill switch's exit ended the game, and when" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export HOLD="$TEST_TMP/hold" GOTG_STREAM_GAME_GRACE=2
  touch "$HOLD"
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  # The emulator, which leaves when told; gamescope (the stub) leaves with it.
  sleep 300 &
  local emu=$!
  fake_killswitch "g$id" "$emu" "kill $emu; rm -f $HOLD"
  local ks=$KS_FAKE
  kill -TERM "$game_pid"
  wait_for 15 gone "$game_pid"
  grep -q "asked the kill switch (pid $ks) to exit the game (pid $emu)" "$TEST_TMP/game.err"
  grep -q "g$id: the game exited [0-9.]* s after being asked" "$TEST_TMP/game.err"
  ! grep -q "stopping gamescope\|stopping it" "$TEST_TMP/game.err"
}

@test "the emulator under gamescope is asked to quit itself, so it flushes before gamescope goes" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export GOTG_STREAM_GAME_GRACE=5 FLUSHED="$TEST_TMP/flushed"
  # gamescope runs the game and leaves when it does; the game writes its save on SIGTERM.
  make_stub "$BACKEND/bin/gamescope" \
    'python3 -c "import os,signal,sys,time; signal.signal(signal.SIGTERM, lambda *a: (open(os.environ[\"FLUSHED\"], \"w\").close(), sys.exit(0))); time.sleep(300)" &' \
    'wait $!'
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  # A kill switch whose command line names no game, as on the desktop.
  fake_killswitch "g$id" "" "true"
  printf '%s\0' /nix/store/x-gotg-killswitch/libexec/gotg-killswitch --grace-ms 300 >"$GOTG_PROC/$KS_FAKE/cmdline"
  kill -TERM "$game_pid"
  wait_for 15 gone "$game_pid"
  [ -e "$FLUSHED" ]
  grep -q "g$id: the kill switch's command line names no game: .*gotg-killswitch --grace-ms 300" "$TEST_TMP/game.err"
  grep -q "g$id: asked the game to quit: [0-9]* python3" "$TEST_TMP/game.err"
  grep -q "g$id: the game exited [0-9.]* s after being asked" "$TEST_TMP/game.err"
  ! grep -q "stopping gamescope" "$TEST_TMP/game.err"
  kill "$KS_FAKE" 2>/dev/null || true
}

@test "a request the page already ended is said calmly, not warned about" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  export HOLD="$TEST_TMP/hold"
  touch "$HOLD"
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  curl -fsS -H "Authorization: Bearer $DAN_TOKEN" -X POST "$GOTG_SERVICE_URL/stream/requests/$id" \
    -d '{"state": "ended", "reason": "the page stopped the stream"}' >/dev/null
  rm -f "$HOLD"
  wait_for 15 gone "$game_pid"
  grep -q "request $id was already ended" "$TEST_TMP/game.err"
  ! grep -q "warning: could not tell" "$TEST_TMP/game.err"
}

@test "a session's kill switch is found under pipefail however large its environment" {
  load_client_libs
  set -o pipefail
  # Past a pipe's buffer, `tr <environ | grep -q` lost tr to SIGPIPE once grep had its match.
  # Its own id: the lookup reads all of /proc, where parallel runs keep kill switches too.
  local big sid="s$BASHPID"
  big="$(head -c 60000 /dev/zero | tr '\0' x)"
  # Waited for by its ready file: its cmdline names gotg-killswitch before the exec too.
  GOTG_STREAM_SESSION="$sid" B1="$big" B2="$big" B3="$big" real_killswitch "$BASHPID"
  [ "$(GOTG_PROC=/proc stream_session_killswitch "$sid")" = "$KS_REAL" ]
  kill "$KS_REAL"
}

@test "once the game the kill switch watches has gone, the session's plumbing is reaped at once" {
  game_host
  gotg stream request desk "$GAME"
  local id="$output"
  # Real processes throughout: the kill switch, the game and what the launcher leaves.
  export GOTG_PROC=/proc GOTG_STREAM_GAME_GRACE=8 FLUSHED="$TEST_TMP/flushed"
  make_stub "$BACKEND/bin/gamescope" \
    'sleep 300 &' \
    'bash -c "python3 -c \"import os,signal,sys,time; signal.signal(signal.SIGTERM, lambda *a: (open(os.environ[\\\"FLUSHED\\\"], \\\"w\\\").close(), sys.exit(0))); time.sleep(300)\"" &' \
    'echo $! >"'"$TEST_TMP"'/game.pid"' \
    'wait'
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$id" playing
  wait_for 5 test -s "$TEST_TMP/game.pid"
  local watched
  watched="$(cat "$TEST_TMP/game.pid")"
  GOTG_STREAM_SESSION="g$id" real_killswitch "$watched"
  local ks=$KS_REAL
  kill -TERM "$game_pid"
  wait_for 30 gone "$game_pid"
  [ -e "$FLUSHED" ]
  grep -q "asked the kill switch (pid $ks) to exit the game (pid $watched)" "$TEST_TMP/game.err"
  grep -q "asked the game to quit: [0-9]* python3" "$TEST_TMP/game.err"
  grep -q "the game exited [0-9.]* s after being asked" "$TEST_TMP/game.err"
  ! grep -q "still running after" "$TEST_TMP/game.err"
  kill "$ks" 2>/dev/null || true
}

# A launch shaped as on the desktop, closed. The wrapper the kill switch
# watches is deaf to SIGTERM; under it the environment's launcher script
# (game.pid) runs the emulator beside a tee; the emulator quits when asked but
# has a child of its own (xdg-screensaver), deaf too, as ares had.
# <session dir or "">: where gotg-play wrote game.pid, per the kill switch's environment.
deaf_launch_closed() {
  local session="$1" h="$TEST_TMP/helpers"
  gotg stream request desk "$GAME"
  CLOSED_ID="$output"
  export GOTG_PROC=/proc GOTG_STREAM_GAME_GRACE=8 SESSION="$TEST_TMP/play-session" HELPERS="$h"
  mkdir -p "$SESSION" "$h"
  ln -sf "$(command -v bash)" "$h/xdg-screensaver"
  printf '%s\n' "#!$(command -v bash)" \
    'trap "" TERM' \
    'python3 -c "import os, signal, subprocess, time; signal.signal(signal.SIGTERM, signal.SIG_DFL); subprocess.Popen([os.environ[\"HELPERS\"] + \"/xdg-screensaver\", \"-c\", \"trap \\\"\\\" TERM; while :; do sleep 0.1; done\"]); open(os.environ[\"SESSION\"] + \"/emu.ready\", \"w\").write(str(os.getpid())); time.sleep(300)" &' \
    'sleep 300 | tee /dev/null &' \
    'wait' >"$h/ares-launcher"
  chmod +x "$h/ares-launcher"
  make_stub "$BACKEND/bin/gamescope" \
    'bash -c '"'"'trap "" TERM; "$HELPERS/ares-launcher" & echo $! >"$SESSION/game.pid"; wait'"'"' &' \
    'echo $! >"'"$TEST_TMP"'/wrapper.pid"' \
    'wait'
  WAYLAND_DISPLAY=wayland-1 SWAYSOCK=/run/sway.sock "$GOTG_BIN" stream game 2>"$TEST_TMP/game.err" &
  local game_pid=$!
  wait_for 30 request_is "$CLOSED_ID" playing
  wait_for 5 test -s "$SESSION/game.pid"
  wait_for 5 test -s "$TEST_TMP/wrapper.pid"
  # Every step is waited for, not slept on: a slow runner closed before the
  # emulator or the kill switch was there.
  wait_for 20 test -s "$SESSION/emu.ready"
  local wrapper
  wrapper="$(cat "$TEST_TMP/wrapper.pid")"
  GOTG_STREAM_SESSION="g$CLOSED_ID" GOTG_SESSION_DIR="$session" real_killswitch "$wrapper"
  local ks=$KS_REAL
  kill -TERM "$game_pid"
  wait_for 30 gone "$game_pid"
  kill "$ks" 2>/dev/null || true
}

@test "a closed game ends the session once its own process is gone, not the launcher's helpers" {
  game_host
  # 2026-12-18: the emulator quit when asked, then the session waited the
  # whole grace on danstick, the gotg shells, tee and xdg-screensaver.
  deaf_launch_closed "$TEST_TMP/play-session"
  local id="$CLOSED_ID"
  grep -q "g$id: the kill switch's game.pid is [0-9]* ares-launcher" "$TEST_TMP/game.err"
  # The emulator alone: not its launcher script, its tee or its xdg-screensaver.
  local asked
  asked="$(grep "g$id: asked the game to quit: " "$TEST_TMP/game.err")"
  [[ "$asked" == *"quit: $(cat "$TEST_TMP/play-session/emu.ready") "* ]]
  ! grep -qE '; [0-9]+ ' <<<"$asked"
  # Timing is the load's; that the grace was not waited out is the log's.
  grep -q "g$id: the game exited [0-9.]* s after being asked" "$TEST_TMP/game.err"
  ! grep -q "still running after" "$TEST_TMP/game.err"
  run request_record "$id"
  [[ "$(jq -r '"\(.state) \(.reason)"' <<<"$output")" == "ended the stream was closed; saves "* ]]
}

@test "without a game.pid, the game has exited once only the launcher's plumbing is left" {
  game_host
  deaf_launch_closed ""
  local id="$CLOSED_ID"
  grep -q "g$id: no game.pid from the kill switch" "$TEST_TMP/game.err"
  grep -q "g$id: the game exited [0-9.]* s after being asked" "$TEST_TMP/game.err"
  ! grep -q "still running after" "$TEST_TMP/game.err"
}

# A Plasma session: gotg-kwin-output in the root answering `check` (refused
# while KWIN_DENY is set) and holding Virtual-<name> until killed (failing as
# KWin does while KWIN_FAIL is set); busctl and kscreen-doctor recorded.
fake_kwin() {
  export KWIN_LOG="$TEST_TMP/kwin.log" XDG_DATA_HOME="$TEST_TMP/share" GOTG_KWIN_GRANT_WAIT=1
  export GOTG_BUSCTL="$TEST_TMP/busctl" GOTG_KSCREEN_DOCTOR="$TEST_TMP/kscreen-doctor"
  export GOTG_SETSID="${GOTG_SETSID:-$TEST_TMP/setsid}"
  [ -x "$GOTG_SETSID" ] || make_stub "$GOTG_SETSID" 'exec "$@"'
  make_stub "$BACKEND/bin/gotg-kwin-output" 'echo "$*" >>"$KWIN_LOG"' \
    'case "$1" in' \
    '  check) [ -z "${KWIN_DENY:-}" ] || { echo "gotg-kwin-output: KWin does not offer zkde_screencast_unstable_v1 to this program" >&2; exit 1; } ;;' \
    '  hold) [ -z "${KWIN_FAIL:-}" ] || { echo "gotg-kwin-output: KWin would not make Virtual-$2: Unsupported compositing type" >&2; exit 1; }' \
    '    echo "ready Virtual-$2"; trap "echo released >>\"$KWIN_LOG\"; exit 0" TERM; while :; do sleep 0.1; done ;;' \
    'esac'
  make_stub "$GOTG_BUSCTL" 'echo "$*" >>"'"$TEST_TMP"'/busctl.log"'
  make_stub "$GOTG_KSCREEN_DOCTOR" 'echo "$*" >>"'"$TEST_TMP"'/kscreen.log"'
}

kde_run() { WAYLAND_DISPLAY=wayland-1 XDG_CURRENT_DESKTOP=KDE gotg "$@"; }

holder_pid() { cat "$GOTG_STATE_DIR/stream-kwin-output.pid"; }
holder_running() { [ -f "$GOTG_STATE_DIR/stream-kwin-output.pid" ] && kill -0 "$(holder_pid)" 2>/dev/null; }

@test "a Plasma host captures KWin's virtual output by name, granted to the holder and to Sunshine" {
  fake_kwin
  gotg stream host --name deck
  kde_run stream run
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"capture kwin, screen Virtual-gotg"* ]]
  grep -qx 'capture = kwin' "$(sunshine_dir)/sunshine.conf"
  grep -qx 'output_name = Virtual-gotg' "$(sunshine_dir)/sunshine.conf"
  [ "$(cat "$GOTG_STATE_DIR/stream-headless")" = Virtual-gotg ]
  # KWin matches Exec against the running program: the store path, not the root's link.
  local apps="$XDG_DATA_HOME/applications"
  grep -qx "Exec=$(readlink -f "$BACKEND/bin/gotg-kwin-output")" "$apps/gotg-kwin-output.desktop"
  grep -qx 'X-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1' "$apps/gotg-kwin-output.desktop"
  grep -qx "Exec=$(readlink -f "$BACKEND/bin/sunshine")" "$apps/gotg-sunshine.desktop"
  # Made per session, at the client's size: nothing on the desk yet.
  ! grep -q '^hold' "$KWIN_LOG"
}

@test "a Plasma whose KWin refuses the holder stays on the portal, streaming no games" {
  fake_kwin
  gotg stream host --name deck
  KWIN_DENY=1 kde_run stream run
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"KWin will not make a display for the stream, so this host streams no games"* ]]
  grep -qx 'capture = portal' "$(sunshine_dir)/sunshine.conf"
  ! grep -q '^output_name' "$(sunshine_dir)/sunshine.conf"
  [ ! -e "$GOTG_STATE_DIR/stream-headless" ]
  gotg stream beat
  run curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$GOTG_SERVICE_URL/stream/hosts?version=2"
  [ "$(jq -c '.hosts[0].platforms' <<<"$output")" = '[]' ]
}

@test "prep makes the virtual output at the client's size, away from the desk; undo drops it" {
  fake_kwin
  gotg stream host --name deck
  kde_run stream run
  SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 SUNSHINE_CLIENT_FPS=60 kde_run stream prep
  [ "$status" -eq 0 ]
  grep -qx 'hold gotg 1280x800' "$KWIN_LOG"
  holder_running
  local first
  first="$(holder_pid)"
  grep -qx 'output.Virtual-gotg.position.20000,0' "$TEST_TMP/kscreen.log"
  # The next session's size is the next client's: a new output, the old one gone.
  SUNSHINE_CLIENT_WIDTH=1920 SUNSHINE_CLIENT_HEIGHT=1080 kde_run stream prep
  [ "$status" -eq 0 ]
  grep -qx 'hold gotg 1920x1080' "$KWIN_LOG"
  wait_for 5 gone "$first"
  holder_running
  local second
  second="$(holder_pid)"
  kde_run stream undo
  [ "$status" -eq 0 ]
  wait_for 5 gone "$second"
  [ "$(grep -c released "$KWIN_LOG")" = 2 ]
  grep -q 'unloadScript s gotg-stream-place' "$TEST_TMP/busctl.log"
}

@test "KWin refusing the output at prep is a refusal with its reason, never the Deck's panel" {
  fake_kwin
  gotg stream host --name deck
  kde_run stream run
  KWIN_FAIL=1 kde_run stream prep
  [ "$status" -ne 0 ]
  [[ "$stderr" == *"deck cannot stream: KWin would not make its screen Virtual-gotg (KWin would not make Virtual-gotg: Unsupported compositing type)"* ]]
  [[ "$(jq -r .reason "$GOTG_STATE_DIR/stream-refusal.json")" == *"KWin would not make its screen"* ]]
  ! holder_running
}

@test "Sunshine and its apps get the backend's GL and VA-API drivers on a machine without its own" {
  mkdir -p "$BACKEND/share/gotg"
  echo 'export LIBVA_DRIVERS_PATH=/nix/store/x-mesa/lib/dri' >"$BACKEND/share/gotg/foreign-gl.sh"
  make_stub "$BACKEND/bin/sunshine" 'echo "LIBVA_DRIVERS_PATH=${LIBVA_DRIVERS_PATH:-}" >>"'"$TEST_TMP"'/sunshine.log"'
  gotg stream host --name deck
  kde_run stream run
  [ "$status" -eq 0 ]
  [ "$(tail -n1 "$TEST_TMP/sunshine.log")" = LIBVA_DRIVERS_PATH=/nix/store/x-mesa/lib/dri ]
}

# game_host's Plasma twin: the Deck in Desktop Mode, set up and running.
kde_game_host() {
  fake_kwin
  fake_pactl
  export GOTG_STREAM_DIR="$TEST_TMP/sessions"
  make_stub "$BACKEND/bin/gamescope" 'printf "%s\n" "$*" >"'"$TEST_TMP"'/gamescope.log"'
  make_stub "$BACKEND/bin/gotg-stream-session" \
    'case "$1" in --list) for f in "$GOTG_STREAM_DIR"/*/session.json; do [ -f "$f" ] && kill -0 "$(jq -r .pid "$f")" 2>/dev/null && jq -c . "$f"; done ;; esac; true'
  mkdir -p "$GOTG_STATE_DIR/games/gba.usa.donkey_kong_country"
  gotg stream host --name deck
  kde_run stream run
  [ "$status" -eq 0 ]
  gotg stream beat
}

# The placement script `prep` loaded, run in a stand-in for KWin's workspace
# with the desk focused (1) or not (0), for the game window of <pid>.
kwin_place_run() {
  local fx="$BATS_TEST_DIRNAME/fixtures"
  cat "$fx/kwin-workspace.js" "$GOTG_STATE_DIR/stream-kwin-place.js" "$fx/kwin-check.js" >"$TEST_TMP/kwin-run.js"
  KWIN_DESK="$1" KWIN_GAME_PID="$2" qjs --std "$TEST_TMP/kwin-run.js"
}

@test "GOTG game on Plasma: gamescope sent to Virtual-gotg by a KWin script for its pid, the desk's focus kept" {
  kde_game_host
  run curl -fsS -H "Authorization: Bearer $DAN_TOKEN" "$GOTG_SERVICE_URL/stream/hosts?game=$GAME"
  [ "$(jq -r '.hosts[0].platforms | index("gba") != null' <<<"$output")" = true ]
  [ "$(jq -c '.hosts[0].game | {installed, runnable}' <<<"$output")" = '{"installed":true,"runnable":true}' ]
  gotg stream request deck "$GAME"
  local id="$output"
  SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 SUNSHINE_CLIENT_FPS=60 kde_run stream game
  [ "$status" -eq 0 ]
  [[ "$(head -n1 "$TEST_TMP/gamescope.log")" == "-W 1280 -H 800 "*"/gotg play $GAME --plain" ]]
  local script="$GOTG_STATE_DIR/stream-kwin-place.js"
  grep -q "loadScript ss $script gotg-stream-place" "$TEST_TMP/busctl.log"
  grep -q 'org.kde.kwin.Scripting start' "$TEST_TMP/busctl.log"
  grep -Eq '^const pid = [0-9]+, want = "Virtual-gotg";$' "$script"
  # KWin activates the game after placing it, and gamescope asks again: the
  # Konsole on the panel keeps focus, or gets it when nothing had it.
  local pid
  pid="$(sed -n 's/^const pid = \([0-9]*\),.*/\1/p' "$script")"
  run kwin_place_run 1 "$pid"
  [ "$output" = "Virtual-gotg fullscreen=true taskbar=false active=Konsole,Konsole" ]
  run kwin_place_run 0 "$pid"
  [ "$output" = "Virtual-gotg fullscreen=true taskbar=false active=Konsole,Konsole" ]
  # Another program's window is not the session's.
  run kwin_place_run 1 1
  [ "$output" = "eDP-1 fullscreen=false taskbar=true active=DK64 | gamescope,DK64 | gamescope" ]
  [ "$(request_record "$id" | jq -r .state)" = ended ]
}

@test "GOTG on Plasma: the picker in gamescope on the virtual output, off the desk's wayland" {
  kde_game_host
  SUNSHINE_CLIENT_WIDTH=1280 SUNSHINE_CLIENT_HEIGHT=800 SUNSHINE_CLIENT_FPS=60 kde_run stream picker
  [ "$status" -eq 0 ]
  [ "$(cat "$TEST_TMP/gamescope.log")" = "-W 1280 -H 800 -r 60 -f -- env -u WAYLAND_DISPLAY $GOTG_STATE_DIR/stream/bin/gotg-stream-session --backend sunshine" ]
  grep -q "loadScript ss" "$TEST_TMP/busctl.log"
}

@test "a Plasma desk behind its lock screen is locked" {
  kde_game_host
  mkdir -p "$GOTG_PROC/78"
  echo kscreenlocker_g >"$GOTG_PROC/78/comm"
  gotg stream beat
  [ "$(hosts_v2 | jq -r .busy)" = locked ]
}

@test "stream stop on Plasma lets go of the virtual output" {
  fake_kwin
  gotg stream host --name deck
  kde_run stream run
  kde_run stream prep
  holder_running
  local pid
  pid="$(holder_pid)"
  kde_run stream stop
  [ "$status" -eq 0 ]
  wait_for 5 gone "$pid"
  [ ! -e "$GOTG_STATE_DIR/stream-headless" ]
}
