#!/usr/bin/env bash
# Before/after for GOTG #383 from two `gotg qa` runs' video.mkv (frame at 50 s).
set -euo pipefail
F=$1/share/fonts/truetype/DejaVuSans.ttf
t() { magick -size "$1" xc:'#222' -fill "$2" -font $F -pointsize "$3" -gravity center -annotate +0+0 "$4" "$5"; }
magick before.png -resize 50% b0.png; magick after.png -resize 50% a0.png
t 640x50 white 19 "Before: no switch set (PCSX2.ini has no OSD or queue keys)" bt.png
t 640x50 white 19 "After: GOTG_PCSX2_STATS=1 GOTG_PCSX2_FRAME_QUEUE=1" at.png
magick after.png -crop 300x170+980+0 +repage -resize 200% zc.png
t 1280x44 white 19 "After, enlarged: speed, EE/GS/GPU load, frame times" zt.png
t 1280x40 '#ccc' 15 "gotg qa ps2/usa.star_wars_battlefront_ii_v2_01 --machine deck, branch 9923a7d0. Speeds are llvmpipe's, not the Deck's." ft.png
magick \( bt.png b0.png -append \) \( at.png a0.png -append \) +append top.png
magick zc.png -background '#222' -gravity center -extent 1280x360 z2.png
magick top.png zt.png z2.png ft.png -append pr383.png
