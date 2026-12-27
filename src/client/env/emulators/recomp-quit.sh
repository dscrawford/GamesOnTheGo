# recomp-quit <settings dir under ~/.config> <port> [args...]: an N64Recomp port that SIGTERM ends.
# In a game RecompFrontend answers SIGTERM with a "quit?" prompt and has no other exit (input_events.cpp).
set -u

config="$HOME/.config/$1"
shift

"$@" <&0 &
port=$!
ended=""

# shellcheck disable=SC2329 # called from quit
settled() {
  [ -z "$(find "$config" -newer "$mark" -print -quit 2>/dev/null)" ] &&
    [ -z "$(find "$config/saves" -name "*.temp" -print -quit 2>/dev/null)" ]
}

# A save is on disk ~10 ms after the game writes it and a clean quit flushes
# nothing more, so once the saves have settled ending the port loses nothing.
# The first two windows let a port that does exit on SIGTERM go by itself.
# shellcheck disable=SC2329 # runs from the trap
quit() {
  trap '' TERM INT HUP
  kill -TERM "$port" 2>/dev/null || return 0
  mark="$(mktemp)"
  for window in 1 2 3 4 5 6; do
    touch "$mark"
    for _ in 1 2 3 4 5; do
      sleep 0.1
      kill -0 "$port" 2>/dev/null || break 2
    done
    if [ "$window" -ge 2 ] && settled; then
      break
    fi
  done
  rm -f "$mark"
  if kill -0 "$port" 2>/dev/null; then
    kill -KILL "$port" 2>/dev/null
    ended=1
  fi
}

trap quit TERM INT HUP
status=0
wait "$port" 2>/dev/null || status=$?
while kill -0 "$port" 2>/dev/null; do
  status=0
  wait "$port" 2>/dev/null || status=$?
done
[ -z "$ended" ] || exit 143
# A wait the trap interrupted returned the signal, not the port's status.
wait "$port" 2>/dev/null
last=$?
[ "$last" -eq 127 ] || status=$last
exit "$status"
