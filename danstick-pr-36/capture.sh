#!/usr/bin/env bash
# Runs `danstick-rs forget --help` against a scratch profile folder and shows what is left.
bin="$1"; root="$(mktemp -d)"
mkdir -p "$root/data/danstick/devices"
echo '{"signature":"045e:0b13","mappings":{}}' > "$root/data/danstick/devices/045e_0b13_Xbox_Wireless_Controller.json"
export XDG_DATA_HOME="$root/data" XDG_CONFIG_HOME="$root/config" XDG_RUNTIME_DIR="$root/run"
echo "\$ ls devices/"; ls "$root/data/danstick/devices"
echo "\$ danstick forget --all --help"; "$bin" forget --all --help </dev/null 2>&1 | head -8; echo "[exit ${PIPESTATUS[0]}]"
echo "\$ ls devices/"; ls "$root/data/danstick/devices"; echo "($(ls "$root/data/danstick/devices" | wc -l) profile(s) left)"
