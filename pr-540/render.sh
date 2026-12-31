#!/usr/bin/env bash
# Before/after panels for the PR, from before.txt / after.txt made off the real files.
set -euo pipefail
cd "$(dirname "$0")/run"
font=$(fc-match -f '%{file}' 'DejaVu Sans Mono')
bold=$(fc-match -f '%{file}' 'DejaVu Sans:bold')
panel() { magick -background '#1e1e1e' -fill '#e6e6e6' -font "$font" -pointsize 15 label:@"$1" -bordercolor '#1e1e1e' -border 14 \
  \( -background "$3" -fill white -font "$bold" -pointsize 20 label:"$2" -bordercolor "$3" -border 14x9 \) +swap -gravity northwest -append "$4"; }
panel before.txt "Before: the port reads its own bindings.txt" '#8a2b2b' b.png
panel after.txt "After: bindings.gotg.txt, keys cleared (keyboard not seated)" '#2b6e3a' a.png
magick "$1" -background "#777" -bordercolor "#777" -border 6 atlas.png
magick -background white -font "$bold" -pointsize 18 label:"New: prompt atlases (xbox; keyboard when it holds seat 1), sms-prompts.nix" atlas.png -gravity west -append -bordercolor white -border 10 c.png
magick b.png a.png -background white -gravity northwest +append -bordercolor white -border 10 c.png -append ../sms-controls.png
