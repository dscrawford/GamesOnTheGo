#!/usr/bin/env bash
# usage: loop.sh <label> <runs> ; runs the slots test with the loading/states tests beside it, under CPU load
set -u
label=$1 runs=$2
cd /workspace/GamesOnTheGo/rust
. /workspace/scripts/env.sh
bin=$(cargo test -p gotg-killswitch --lib --no-run --message-format=json 2>/dev/null | jq -r 'select(.executable != null) .executable' | tail -1)
echo "binary: $bin"
# load: 8 busy loops, as the Deck's load average of 8-11
for i in $(seq 8); do (while :; do :; done) & done
trap 'kill $(jobs -p) 2>/dev/null' EXIT
fail=0
for n in $(seq "$runs"); do
  if ! "$bin" --test-threads=16 loading:: states:: >/tmp/run-$label.log 2>&1; then
    fail=$((fail+1)); grep -m4 "DIAG\|panicked" /tmp/run-$label.log | sed "s/^/  run $n: /"
  fi
done
echo "$label: $fail failed of $runs"
