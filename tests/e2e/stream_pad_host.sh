#!/usr/bin/env bash
# A stream host and a paired Moonlight for test_stream_pad.py: Sunshine on an Xvfb
# with x264, as nix/checks/settings-stream.nix pairs them. <dir> holds everything.
set -euo pipefail
dir="$1"
moonlight="${GOTG_E2E_MOONLIGHT:-gotg-e2e-moonlight}"
mkdir -p "$dir/sun" "$dir/run"
chmod 700 "$dir/run"
cd "$dir"
export HOME="$dir" XDG_RUNTIME_DIR="$dir/run"

Xvfb :41 -screen 0 1280x800x24 -nolisten tcp >xvfb.log 2>&1 &
echo $! >>pids
pulseaudio -n --daemonize=no --exit-idle-time=-1 -L module-native-protocol-unix \
  -L "module-null-sink sink_name=sink-sunshine" >pulse.log 2>&1 &
echo $! >>pids
cat >sun/sunshine.conf <<CONF
capture = x11
encoder = software
sw_preset = ultrafast
origin_web_ui_allowed = pc
min_log_level = debug
audio_sink = sink-sunshine
file_apps = $dir/sun/apps.json
credentials_file = $dir/sun/creds.json
file_state = $dir/sun/state.json
log_path = $dir/sun/sunshine.log
pkey = $dir/sun/key.pem
cert = $dir/sun/cert.pem
CONF
echo '{"env": {}, "apps": [{"name": "GOTG game", "image-path": ""}]}' >sun/apps.json
DISPLAY=:41 sunshine sun/sunshine.conf --creds gotg check >/dev/null 2>&1
DISPLAY=:41 sunshine sun/sunshine.conf >sun/out.log 2>&1 &
echo $! >>pids
api() { curl -sk -u gotg:check -H 'Content-Type: application/json' "$@" https://localhost:47990/api/pin; }
for _ in $(seq 240); do api >/dev/null && break; sleep 0.5; done

home="$GOTG_CONFIG_DIR/stream/moonlight"
paired() { grep -qs 'apps.size=' "$home/Moonlight Game Streaming Project/Moonlight.conf"; }
trusted() {
  curl -sk -u gotg:check https://localhost:47990/api/clients/list |
    jq -e '.named_certs | any(.name == "check")' >/dev/null
}
# The PIN goes to Sunshine once per pending request, never before it is listed.
pair_once() {
  local sent="" id pid
  XDG_CONFIG_HOME="$home" QT_QPA_PLATFORM=offscreen "$moonlight" pair 127.0.0.1 --pin 4321 >pair.log 2>&1 &
  pid=$!
  for _ in $(seq 240); do
    id="$(api | jq -r '.pairings[-1].id // empty')"
    if [ -n "$id" ] && [ "$id" != "$sent" ]; then
      api -X POST -d "{\"pairing_id\": \"$id\", \"pin\": \"4321\", \"name\": \"check\"}" >>pin.log 2>&1 &
      sent="$id"
    fi
    if paired && trusted; then
      kill "$pid" 2>/dev/null || true
      return 0
    fi
    if grep -q "Incorrect PIN" pair.log || ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.5
  done
  kill "$pid" 2>/dev/null || true
  return 1
}
pair_once || pair_once || {
  tail -n 30 pair.log >&2
  grep -av CAP_SYS_ADMIN sun/sunshine.log | tail -n 40 >&2
  echo "Moonlight never paired" >&2
  exit 1
}
echo paired
