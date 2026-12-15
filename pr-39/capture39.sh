#!/usr/bin/env bash
# capture39.sh <repo> <before.txt> <after.txt>: two Moonlight clients' pickers
# on one host, without and with gotg-stream-session. The "picker" prints the
# danstick socket it would use, computed as gotg_ui/danstick.py does.
set -uo pipefail
repo="$1" before="$2" after="$3"
t="$(mktemp -d)"
export XDG_RUNTIME_DIR="$t/run/user/1000" WAYLAND_DISPLAY=wayland-1
mkdir -p "$XDG_RUNTIME_DIR" "$t/bin"
python3 -c 'import socket,sys,time; s=socket.socket(socket.AF_UNIX); s.bind(sys.argv[1]); time.sleep(30)' \
  "$XDG_RUNTIME_DIR/wayland-1" &
sock=$!
sleep 0.5
cat >"$t/bin/gotg-ui" <<EOF
#!$BASH
python3 -I -c "import sys; sys.path.insert(0, \"$repo/src/ui\"); from gotg_ui.danstick import socket_path; print('  danstick socket:', socket_path())"
EOF
chmod +x "$t/bin/gotg-ui"
short() { sed "s#$t##g"; }
{
  echo '# Sunshine runs the picker for each client'
  for c in 1 2; do
    echo "\$ gotg-ui            # client $c"
    "$t/bin/gotg-ui" | short
  done
  echo
  echo '=> one socket, so one danstick for both clients'
} >"$before"
{
  echo '# the app is gotg-stream-session instead'
  for c in 1 2; do
    echo "\$ gotg-stream-session --id client$c"
    GOTG_PICKER="$t/bin/gotg-ui" bash "$repo/src/stream/gotg-stream-session.sh" --id "client$c" | short
  done
  echo
  echo "=> a danstick per session"
  echo
  echo '$ gotg-stream-session --print sunshine | jq -c .'
  bash "$repo/src/stream/gotg-stream-session.sh" --print sunshine | jq -c '.cmd |= sub(".*/";".../")'
} >"$after"
kill "$sock" 2>/dev/null
rm -rf "$t"
