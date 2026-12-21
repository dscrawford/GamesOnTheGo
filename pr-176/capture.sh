#!/usr/bin/env bash
# Runs one tree's own QA preflight and verdict, on this sandbox (no /dev/uinput).
# Usage: capture.sh <tree>
tree="$1"; t=$(mktemp -d)
export GOTG_ROOT="$tree/src/client" GOTG_LIB="$tree/src/client/lib" GOTG_DATA="$tree/src/client/data" \
  GOTG_STATE_DIR="$t/state" GOTG_CONFIG_DIR="$t/config" HOME="$t/home"
mkdir -p "$HOME"; source "$GOTG_LIB/all.sh"
qa_tools_ensure() { :; }   # the tools are a Nix build, the same on both trees
echo '$ ls /dev/uinput'; ls /dev/uinput 2>&1 | sed 's/^/  /'
echo '$ gotg qa <id>   # preflight'
( _qa_preflight ) 2>&1 | sed 's/^/  /'; echo "  [exit ${PIPESTATUS[0]}]"
declare -F qa_pad_mode >/dev/null || exit 0
ff="ffmpeg -hide_banner -loglevel error -y"; r="$t/run"; mkdir -p "$r"
$ff -f lavfi -i sine=frequency=440:duration=6 -ar 48000 "$r/audio.wav"
$ff -f lavfi -i color=red:duration=6:size=320x240:rate=30 "$r/video.mkv"
echo 0 >"$r/status"; echo '{"pad": false, "overlay_at": 0}' >"$r/run.json"
echo '$ verdict of a padless run (6 s of tone, a still screen)'
qa_verdict "$r" 1 6 >/dev/null 2>&1
jq -r '"  pass: \(.pass)", (.checks | to_entries[] | "  \(.key): \(.value.pass)\(if .value.why then "  (\(.value.why))" else "" end)")' "$r/verdict.json"
