#!/usr/bin/env bash
# The reconnect, measured: Sunshine (software x264) on a headless sway "host"
# playing a test pattern as "GOTG game"; GOTG's patched Moonlight on a second
# headless sway "client", driven by the client's own stream_play_moonlight.
# A pick is written to apply.json mid-stream; the client's screen is recorded.
set -euo pipefail
OUT="${1:-/workspace/viz/reconnect/out}"
SUNSHINE="${SUNSHINE:?path to sunshine}"
MOONLIGHT="${MOONLIGHT:?path to gotg-moonlight}"
REPO=/workspace/GamesOnTheGo
pgrep -f "sunshine/sunshine.conf" >/dev/null && { echo "a Sunshine is already running" >&2; exit 1; }
rm -rf "$OUT" && mkdir -p "$OUT"
M=$(nix build --no-link --print-out-paths nixpkgs#mesa | head -1)
G=$(nix build --no-link --print-out-paths nixpkgs#libglvnd | head -1)
export __EGL_VENDOR_LIBRARY_DIRS=$M/share/glvnd/egl_vendor.d LIBGL_DRIVERS_PATH=$M/lib/dri
export LD_LIBRARY_PATH=$G/lib:$M/lib LIBGL_ALWAYS_SOFTWARE=1
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1 WLR_HEADLESS_OUTPUTS=1

pids=()
cleanup() {
  kill "${pids[@]}" 2>/dev/null || true
  pkill -f "sunshine/sunshine.conf" || true
  pkill -f "ffplay -loglevel error -fs" || true
  pkill -f "module-null-sink" || true
  pkill -f "moonlight-qt" || true
  pkill -f "sway -c $OUT/" || true
}
trap cleanup EXIT

# <dir> <WxH> <bg>: a headless sway, its socket name on stdout.
sway_at() {
  mkdir -p "$1" && chmod 700 "$1"
  printf 'output HEADLESS-1 resolution %s bg %s solid_color\ndefault_border none\n' "$2" "$3" >"$1/sway.conf"
  XDG_RUNTIME_DIR="$1" sway -c "$1/sway.conf" >"$1/sway.log" 2>&1 &
  pids+=($!)
  for _ in $(seq 100); do ls "$1"/wayland-? >/dev/null 2>&1 && break; sleep 0.1; done
  basename "$(ls "$1"/wayland-? | head -1)"
}

H="$OUT/host" C="$OUT/client"
HW="$(sway_at "$H" 1920x1080 "#000000")"
CW="$(sway_at "$C" 1280x800 "#a02080")"
# A sound server for the client, as the Deck has; without one Moonlight waits ~5 s for PulseAudio.
XDG_RUNTIME_DIR="$C" pulseaudio -n --daemonize=no --exit-idle-time=-1 --use-pid-file=no \
  -L module-null-sink -L module-native-protocol-unix -L module-always-sink >"$OUT/pulse.log" 2>&1 &
pids+=($!)

# The "game": a test pattern with a running clock, its pid kept.
cat >"$OUT/game.sh" <<EOF
#!/bin/sh
echo \$\$ >>"$OUT/game.pids"
exec ffplay -loglevel error -fs -f lavfi -i "testsrc2=size=1280x720:rate=30,drawtext=text='%{pts\\:hms}':fontsize=72:x=40:y=40:fontcolor=white:box=1:boxcolor=black"
EOF
chmod +x "$OUT/game.sh"
S="$OUT/sunshine"
mkdir -p "$S"
cat >"$S/apps.json" <<EOF
{"env": {}, "apps": [{"name": "GOTG game", "cmd": "$OUT/game.sh", "auto-detach": "false", "wait-all": "true"}]}
EOF
cat >"$S/sunshine.conf" <<EOF
sunshine_name = desk
capture = wlr
encoder = software
sw_preset = ultrafast
keyboard = disabled
mouse = disabled
controller = disabled
origin_web_ui_allowed = pc
file_apps = $S/apps.json
file_state = $S/state.json
credentials_file = $S/credentials.json
pkey = $S/key.pem
cert = $S/cert.pem
log_path = $S/sunshine.log
EOF
(cd "$S" && XDG_RUNTIME_DIR="$H" WAYLAND_DISPLAY="$HW" "$SUNSHINE" "$S/sunshine.conf" --creds gotg gotg >/dev/null 2>&1 || true)
(cd "$S" && XDG_RUNTIME_DIR="$H" WAYLAND_DISPLAY="$HW" HOME="$S" "$SUNSHINE" "$S/sunshine.conf" >"$S/stdout.log" 2>&1) &
pids+=($!)
for _ in $(seq 100); do curl -sk -o /dev/null https://127.0.0.1:47990/ && break; sleep 0.2; done

# The client: GOTG's own Moonlight home, paired by PIN.
export GOTG_CONFIG_DIR="$OUT/gotg-config" GOTG_STATE_DIR="$OUT/gotg-state" GOTG_MOONLIGHT="$MOONLIGHT"
export XDG_RUNTIME_DIR="$C" WAYLAND_DISPLAY="$CW" GOTG_LIB="$REPO/src/client/lib"
mkdir -p "$GOTG_CONFIG_DIR/stream/moonlight" "$GOTG_STATE_DIR"
XDG_CONFIG_HOME="$GOTG_CONFIG_DIR/stream/moonlight" "$MOONLIGHT" pair 127.0.0.1 --pin 4321 >"$OUT/pair.log" 2>&1 &
pair=$!
for _ in $(seq 60); do
  sleep 0.5
  id="$(curl -sk -u gotg:gotg https://127.0.0.1:47990/api/pin | jq -r '.pairings[0].id // empty' 2>/dev/null || true)"
  [[ -n "$id" ]] || continue
  curl -sk -u gotg:gotg -X POST https://127.0.0.1:47990/api/pin -H 'Content-Type: application/json' \
    -d "{\"pairing_id\": \"$id\", \"pin\": \"4321\", \"name\": \"deck\"}" | tee -a "$OUT/pin.log" | grep -q true && break
done
for _ in $(seq 100); do grep -q srvcert "$GOTG_CONFIG_DIR/stream/moonlight/Moonlight Game Streaming Project/Moonlight.conf" 2>/dev/null && break; sleep 0.2; done
kill "$pair" 2>/dev/null || true

# Record the client's screen for the whole run.
XDG_RUNTIME_DIR="$C" WAYLAND_DISPLAY="$CW" wf-recorder -f "$OUT/client.mp4" -r 30 -y >"$OUT/rec.log" 2>&1 &
rec=$!
pids+=($rec)
sleep 1
t0=$(date +%s.%N)
(
  # shellcheck source=/dev/null
  source "$GOTG_LIB/all.sh"
  set +e
  STREAM_LIVE=(desk docked 1920x1080 balanced "" 0 0)
  stream_play_moonlight 127.0.0.1:47989 1920x1080 30 20000
) >"$OUT/client-run.log" 2>&1 &
client=$!
live="$C/gotg/stream"
for _ in $(seq 300); do grep -q 'Video stream is' "$OUT/gotg-state/stream-client.log" 2>/dev/null && break; sleep 0.1; done
XDG_RUNTIME_DIR="$H" WAYLAND_DISPLAY="$HW" grim "$OUT/host.png" || true
sleep 15
echo "pid before: $(tail -n1 "$OUT/game.pids")" | tee "$OUT/summary.txt"
t_apply=$(date +%s.%N)
echo '{"preset": "low", "fps": 30, "bitrate": 0}' >"$live/apply.json"
for _ in $(seq 600); do
  [[ "$(grep -c 'Video stream is' "$OUT/gotg-state/stream-client.log")" -ge 2 ]] && break
  sleep 0.05
done
t_back=$(date +%s.%N)
sleep 15
{
  echo "pid after: $(tail -n1 "$OUT/game.pids") (game processes started: $(wc -l <"$OUT/game.pids"))"
  echo "apply at $(echo "$t_apply - $t0" | bc) s; Moonlight's new stream at $(echo "$t_back - $t0" | bc) s"
  grep -E 'Video stream is|Video bitrate|net latency' "$OUT/gotg-state/stream-client.log" | tail -n 6
} | tee -a "$OUT/summary.txt"
kill -TERM "$client" 2>/dev/null || true
sleep 3
kill -INT "$rec"
for _ in $(seq 50); do kill -0 "$rec" 2>/dev/null || break; sleep 0.1; done; kill -9 "$rec" 2>/dev/null || true
echo "recording starts $(echo "$t0" | cut -c1-14), apply at +$(echo "$t_apply - $t0 + 1" | bc) s into the clip" >>"$OUT/summary.txt"
