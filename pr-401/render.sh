#!/usr/bin/env bash
# Titled 2x2 grid of frames from one gotg qa recording. usage: render.sh <title> <legend> <out.png> <label|frame.png>...
set -eu
title=$1 legend=$2 out=$3; shift 3
M=$(nix build nixpkgs#imagemagick --no-link --print-out-paths 2>/dev/null | head -1)/bin/magick
F=$(nix build nixpkgs#dejavu_fonts --no-link --print-out-paths 2>/dev/null | head -1)/share/fonts/truetype/DejaVuSans.ttf
t=$(mktemp -d); i=0; cells=()
for lf in "$@"; do
  i=$((i+1))
  "$M" "${lf##*|}" -background '#111' -fill white -font "$F" -pointsize 18 -size 640x caption:"${lf%%|*}" -gravity center -append "$t/c$i.png"
  cells+=("$t/c$i.png")
done
"$M" montage "${cells[@]}" -tile 2x -geometry +6+6 -background '#111' "$t/grid.png"
"$M" -background '#111' -fill white -font "$F" -pointsize 26 -size 1304x caption:"$title" \
  "$t/grid.png" -pointsize 16 -fill '#ccc' -size 1304x caption:"$legend" -gravity center -append "$out"
rm -rf "$t"
