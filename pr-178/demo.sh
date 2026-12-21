#!/usr/bin/env bash
# The stand-in kill switch, held back half a second before its exec as on a loaded runner.
argv0() { tr '\0' '\n' </proc/$1/cmdline | head -1; }
ms() { echo $(( (${EPOCHREALTIME/./} - ${start/./}) / 1000 )); }
echo "BEFORE: wait_for grep -q gotg-killswitch /proc/\$ks/cmdline"
start=$EPOCHREALTIME
bash -c 'sleep 0.5; exec -a /x/libexec/gotg-killswitch bash -c "trap \"exit 0\" USR1; while :; do sleep 0.1; done" _ --pid "$1"' _ 4242 &
ks=$!
until grep -q gotg-killswitch /proc/$ks/cmdline; do sleep 0.01; done
echo "  passed at $(ms) ms; argv0 then: $(argv0 $ks)  -> the close finds no kill switch"
kill $ks
echo "AFTER: real_killswitch waits for the file written once the USR1 trap is set"
start=$EPOCHREALTIME
export READY=$(mktemp -u); bash -c 'sleep 0.5; exec -a /x/libexec/gotg-killswitch bash -c "trap \"exit 0\" USR1; : >\"\$READY\"; while :; do sleep 0.1; done" _ --pid "$1"' _ 4242 &
ks=$!
r=$READY
until [ -e "$r" ]; do sleep 0.01; done
echo "  passed at $(ms) ms; argv0 then: $(argv0 $ks)  -> the close finds it"
kill $ks; rm -f "$r"
