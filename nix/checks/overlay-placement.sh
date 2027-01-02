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
no_focus [app_id="^gotg-game$"]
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

# The game: a launcher at once, the game's window when asked.
(
  window launcher 0000ff &
  echo $! >"$work/launcher.pid"
  while [ ! -e "$work/start-game" ]; do sleep 0.1; done
  window game 00ff00 &
  wait
) &
game=$!
pids+=("$game")

# Nothing of the game's: red, and focused, which must not move the bar.
window outsider ff0000 &
pids+=($!)

for _ in $(seq 50); do
  [ -S "$work/danstick.sock" ] && break
  sleep 0.1
done
GOTG_OVERLAY_DANSTICK_SOCKET=$work/danstick.sock SDL_RENDER_DRIVER=software \
  "$killswitch" --pid "$game" >"$work/killswitch.log" 2>&1 &
pids+=($!)

# The colour at x,y of a shot, as rrggbb.
pixel() {
  magick "$1" -format "%[hex:p{$2,$3}]" info: | cut -c1-6 | tr 'A-F' 'a-f'
}
shot() {
  sleep "${settle:-2}"
  grim "$out/$1.png" || fail "no shot for $1"
}
# The bar is over a window: its top is not the window's colour, lower down is.
bar_over() {
  local name=$1 x=$2 y=$3 w=$4 h=$5 colour=$6 top low
  top=$(pixel "$out/$name.png" $((x + w / 2)) $((y + 10)))
  low=$(pixel "$out/$name.png" $((x + w / 2)) $((y + h - 10)))
  echo "$name: top of $x,$y ${w}x$h is $top, its bottom $low"
  [ "$low" = "$colour" ] || fail "$name: the window at $x,$y is $low, not $colour"
  [ "$top" != "$colour" ] || fail "$name: no bar over the window at $x,$y"
}
# Nothing drawn at x,y: the colour there is what it is without the bar.
bare() {
  local got
  got=$(pixel "$out/$1.png" "$2" "$3")
  echo "$1: $2,$3 is $got"
  [ "$got" = "$4" ] || fail "$1: $2,$3 is $got, not $4 -- the bar is there"
}

put launcher 700 450 500 300
put outsider 20 500 300 250
swaymsg '[app_id="^gotg-outsider$"] focus' >/dev/null
shot launcher
bar_over launcher 700 450 500 300 0000ff
bare launcher 20 10 000000
bare launcher 1250 10 000000
bare launcher 170 510 ff0000

touch "$work/start-game"
put game 100 60 640 360
swaymsg '[app_id="^gotg-launcher$"] focus' >/dev/null
shot both
bar_over both 700 450 500 300 0000ff
bare both 420 70 00ff00

# The launcher hands off: the bar goes to the game's window.
kill "$(cat "$work/launcher.pid")"
shot handed
bar_over handed 100 60 640 360 00ff00
bare handed 950 460 000000

# Moved and resized: the bar follows, and leaves where it was.
swaymsg '[app_id="^gotg-game$"] resize set 800 500, move position 400 250' >/dev/null
shot moved
bar_over moved 400 250 800 500 00ff00
bare moved 200 70 000000

# Another workspace: out of sight, and the bar with it.
swaymsg workspace 2 >/dev/null
shot away
bare away 800 260 000000
swaymsg workspace 1 >/dev/null
shot back
bar_over back 400 250 800 500 00ff00

grep 'over the game' "$work/killswitch.log" | tee "$out/said.txt"
echo "the bar followed the game's window"
