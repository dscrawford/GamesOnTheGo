#!/usr/bin/env bash
# run.sh <host.sh>: build_failed and build_progress from the PR's host.sh, fed node3's first DK64 lines.
set -u
src="$1" T="$(mktemp -d)"
eval "$(sed -n '/^build_progress() {/,/^}/p; /^build_failed() {/,/^}/p' "$src")"
request_state() { printf '%s\t%s\n' "$2" "$3" >>"$T/states"; }
cat >"$T/lines" <<'L'
building '/nix/store/0aj3ylq9xg3vhhxl7a5kmw8xj2q3v9wq-dk64_tag_anywhere.zip.drv'...
building '/nix/store/1ndh1f0bqw7ghm4j1y1m3jmz3fx6m5c4-sdl3-3.4.16.drv'...
building '/nix/store/2q7bb0hm9y0g6ff1pph2j1w1jk8d4vcz-sdl2-compat-2.32.72.drv'...
error: home directory "/homeless-shelter" exists; please remove it to assure purity of builds without sandboxing
error: could not build n64.usa.donkey_kong_64 from /nix/var/gotg/library, and it has never been built here
L
: >"$T/said"
GOTG_STREAM_REQUEST=434ab322c708f9d1 GOTG_STREAM_PROGRESS_EVERY=0.1 build_progress n64/usa.donkey_kong_64 "$T/root" "$T/said" &
while IFS= read -r l; do echo "$l" >>"$T/said"; sleep 0.5; done < <(head -3 "$T/lines")
mkdir -p "$T/root/bin"; wait
cat "$T/lines" >"$T/said"
cat "$T/states"; printf 'ended\t%s\n' "$(build_failed n64/usa.donkey_kong_64 "$T/said")"
