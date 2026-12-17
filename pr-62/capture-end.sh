#!/usr/bin/env bash
# One checkout's `gotg stream run` around a real Sunshine; a real Moonlight
# (moonlight-embedded, -platform fake) starts GOTG's app, then is closed.
#   capture-end.sh <checkout> <outfile>
set -uo pipefail
checkout="$1" out="$2"
. /workspace/e2e/genv.sh
gotg() { "$checkout/src/client/bin/gotg" "$@"; }
pkill -f 'bin/sunshine /workspace/e2e' ; sleep 2
jq 'del(.end_after)' "$GOTG_CONFIG_DIR/stream-host.json" >/tmp/h && mv /tmp/h "$GOTG_CONFIG_DIR/stream-host.json"
: >"$E/picker.log"
(setsid bash -c "$checkout/src/client/bin/gotg stream run" >"$E/run.out" 2>&1 &)
sleep 6
MAP="$(dirname "$ML")/../share/moonlight/gamecontrollerdb.txt"
"$ML" stream -app GOTG -platform fake -720 -fps 30 -mapping "$MAP" 127.0.0.1 >/dev/null 2>&1 &
m=$!
sleep 8
t0=$(date +%s.%N)
kill -TERM "$m"
sleep 45
picker="$(sed -n 's/^picker \([0-9]*\) started/\1/p' "$E/picker.log")"
rel() { nix shell nixpkgs#python3 -c python3 -c '
import sys,datetime
t0=float(sys.argv[1])
for l in sys.stdin:
    ts=l[1:24]
    t=datetime.datetime.strptime(ts,"%Y-%m-%d %H:%M:%S.%f").timestamp()
    print("%+6.1fs  %s" % (t-t0, l[26:].rstrip().replace("Info: ","")))' "$t0"; }
{
  echo "# Moonlight streams GOTG's app (the picker), then is closed at +0.0s; 45 s later:"
  echo "--- Sunshine's log ---"
  grep -aE "\] ?: Info: (CLIENT|Executing|App exited|Successfully requested|All app)" "$GOTG_STATE_DIR/stream-sunshine.log" |
    sed "s|$checkout/src/client/bin/||; s|/workspace/e2e/root/bin/||" | rel "$t0"
  grep -a "nobody has watched" "$E/run.out" | sed 's/^/        watcher: /'
  echo "--- the picker (pid $picker) ---"
  if kill -0 "$picker" 2>/dev/null; then echo "still running, on the desktop's screen, nobody connected"; else echo "ended: $(grep -c TERM "$E/picker.log") SIGTERM, exited"; fi
  echo '$ gotg stream status | grep ^app'
  gotg stream status 2>&1 | grep '^app' || echo "(no app line)"
} >"$out"
pkill -f 'bin/sunshine /workspace/e2e'; [ -n "$picker" ] && kill "$picker" 2>/dev/null
cat "$out"
