#!/usr/bin/env bash
# Before/after: the painter under headless sway (pixman) with GL unavailable,
# fed the same frames (an exit hold filling). Screens from grim; logs verbatim.
set -euo pipefail
cd "$(dirname "$0")"
F=$(nix build --no-link --print-out-paths nixpkgs#dejavu_fonts)/share/fonts/truetype/DejaVuSans.ttf
M=$(nix build --no-link --print-out-paths nixpkgs#dejavu_fonts)/share/fonts/truetype/DejaVuSansMono.ttf
panel() { # tag title log
  magick "$1.png" -crop 960x300+480+0 +repage -resize 900x \
    \( -size 900x60 xc:'#111' -font "$F" -pointsize 26 -fill white -gravity west -annotate +14+0 "$2" \) +swap -append \
    \( -size 900x110 xc:'#1b1b1b' -font "$M" -pointsize 13 -fill '#ddd' -gravity northwest -annotate +10+10 "@$1.cap" \) -append "$1-panel.png"
}
sed 's/^[0-9:.]*Z gotg-killswitch: //' before.log >before.cap
{ sed 's/^[0-9:.]*Z gotg-killswitch: //' after.log | fold -w 110; } >after.cap
panel before "Before: GL unavailable, nothing is drawn"
panel after "After: the same frames, drawn in software (wl_shm)"
magick before-panel.png after-panel.png +append \
  \( -size 1800x40 xc:'#111' -font "$F" -pointsize 16 -fill '#bbb' -gravity center \
     -annotate +0+0 "Painter under headless sway (pixman), no GL driver; same frames piped in (exit hold filling). Text under each: what it printed." \) -append overlay-software.png
