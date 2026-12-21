#!/usr/bin/env bash
# stream_session_killswitch from a tree's real lib, under pipefail, against a kill switch with a 180 KB environment.
tree="$1"
cd "$tree/src/client" && source lib/common.sh && source lib/cmd-stream.sh
set -o pipefail
big="$(head -c 60000 /dev/zero | tr '\0' x)"
env -i GOTG_STREAM_SESSION=s1 B1="$big" B2="$big" B3="$big" PATH="$PATH" \
  bash -c 'exec -a /x/libexec/gotg-killswitch bash -c "while :; do sleep 0.1; done"' &
ks=$!; sleep 0.5
found=0
for i in $(seq 10); do [[ "$(GOTG_PROC=/proc stream_session_killswitch s1)" == "$ks" ]] && found=$((found + 1)); done
echo "\$ stream_session_killswitch s1   # x10, kill switch pid $ks"
echo "found $found/10, missed $((10 - found))/10"
kill $ks
