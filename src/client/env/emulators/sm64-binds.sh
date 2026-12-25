#!/usr/bin/env bash
# RB as R and both triggers as Z in an sm64coopdx config with no binds yet:
# coopdx's own (configfile.c) put RT on R as well, and Z on LT and the left
# stick's click. A config the game has written keeps what it says.
set -euo pipefail
config="$1"
mkdir -p "$(dirname "$config")"
touch "$config"
grep -q '^key_r ' "$config" || printf 'key_r 0036 100a ffff\n' >>"$config"
grep -q '^key_z ' "$config" || printf 'key_z 0025 101a 101b\n' >>"$config"
