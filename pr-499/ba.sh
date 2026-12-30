#!/usr/bin/env bash
# ba.sh NAME TITLE: before/NAME.png beside after/NAME.png, titled, into ba-NAME.png
set -eu
f=${GOTG_FONT:?}
lab() { magick "$1" -gravity north -crop 900x560+0+0 +repage -background '#222' -gravity north -splice 0x40 -font "$f" -fill white -pointsize 26 -annotate +0+6 "$2" "$3"; }
lab before/$1.png Before /tmp/b.png
lab after/$1.png After /tmp/a.png
magick /tmp/b.png /tmp/a.png -gravity north +append +gravity -background '#111' -gravity north -splice 0x50 -font "$f" -fill white -pointsize 30 -annotate +0+8 "$2" ba-$1.png
