# shellcheck shell=bash
# The bar over the game's window on sway: a "game" shell starting a launcher
# and a game window (foot, flat colours), a window outside it, and grim shots.
# Usage: overlay-placement.sh <gotg-killswitch> <out dir>
set -euo pipefail
killswitch=$1 out=$2
work=${TMPDIR:-/tmp}/placement
rm -rf "$work"
mkdir -p "$work" "$out"
export XDG_RUNTIME_DIR=$work/xdg HOME=$work
mkdir -p "$XDG_RUNTIME_DIR" && chmod 700 "$XDG_RUNTIME_DIR"
export WLR_BACKENDS=headless WLR_RENDERER=pixman WLR_LIBINPUT_NO_DEVICES=1
unset WAYLAND_DISPLAY DISPLAY SWAYSOCK GAMESCOPE_WAYLAND_DISPLAY

pids=()
finish() {
  [ "${#pids[@]}" -eq 0 ] || kill "${pids[@]}" 2>/dev/null || true
}
trap finish EXIT
fail() {
  echo "FAIL: $*" >&2
  tail -30 "$work/killswitch.log" >&2 || true
  exit 1
}

cat >"$work/sway.conf" <<'EOF'
output HEADLESS-1 resolution 1280x800 position 0 0 bg #000000 solid_color
default_border none
default_floating_border none
focus_on_window_activation none
for_window [app_id="^gotg-"] floating enable

xwayland disable
EOF
sway -c "$work/sway.conf" >"$work/sway.log" 2>&1 &
pids+=($!)
for _ in $(seq 100); do
  SWAYSOCK=$(find "$XDG_RUNTIME_DIR" -maxdepth 1 -name 'sway-ipc.*.sock' | head -1)
  [ -n "$SWAYSOCK" ] && [ -S "$XDG_RUNTIME_DIR/wayland-1" ] && break
  sleep 0.1
done
[ -n "$SWAYSOCK" ] || fail "sway did not start: $(cat "$work/sway.log")"
export SWAYSOCK WAYLAND_DISPLAY=wayland-1

# A window of one flat colour: foot, with nothing in it.
window() {
  exec foot -o pad=0x0 -o "colors-dark.background=$2" -o "colors-dark.foreground=$2" \
    -o cursor.color="$2 $2" -a "gotg-$1" sleep 1000 >/dev/null 2>&1
}
is_up() {
  swaymsg -t get_tree | grep -q "\"app_id\": \"gotg-$1\""
}
put() {
  local id=$1
  for _ in $(seq 100); do
    is_up "$id" && break
    sleep 0.1
  done
  is_up "$id" || fail "no $id window"
  swaymsg "[app_id=\"^gotg-$id\$\"] resize set $4 $5, move position $2 $3" >/dev/null
}

# The stand-in danstick: a room with nobody seated, said to each client.
python3 -I -c '
import socket, sys, threading
s = socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); s.listen(4)
line = b"{\"event\":\"state\",\"players\":[],\"slots\":4}\n"
def serve(c):
    c.sendall(line)
    while c.recv(4096): pass
while True:
    c, _ = s.accept(); threading.Thread(target=serve, args=(c,), daemon=True).start()
' "$work/danstick.sock" &
pids+=($!)

(window game 00ff00 &
 wait) &
game=$!
pids+=("$game")
window outsider ff0000 &
pids+=($!)
for _ in $(seq 50); do [ -S "$work/danstick.sock" ] && break; sleep 0.1; done
GOTG_OVERLAY_DANSTICK_SOCKET=$work/danstick.sock SDL_RENDER_DRIVER=software \
  "$killswitch" --pid "$game" >"$work/killswitch.log" 2>&1 &
pids+=($!)
put game 420 240 820 520
put outsider 30 420 330 300
swaymsg '[app_id="^gotg-outsider$"] focus' >/dev/null
sleep 3
grim "$out/scene.png"
