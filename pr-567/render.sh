# Stacks the before/after grim shots (scene.sh run with development's and the PR's gotg-killswitch).
set -e
font=$(fc-match -f '%{file}' DejaVuSans:bold 2>/dev/null || true)
label() { magick "$1" -resize 1280x \( -size 1280x90 xc:white -font "${font:-DejaVu-Sans-Bold}" -pointsize 44 -fill black -gravity west -annotate +24+0 "$2" \) +swap -append "$3"; }
label before/scene.png "Before: bar at the top of the screen" b.png
label after/scene.png "After: bar on the game window (green)" a.png
magick b.png \( -size 1280x24 xc:white \) a.png \( -size 1280x70 xc:white -font "${font:-DejaVu-Sans-Bold}" -pointsize 30 -fill '#444' -gravity west -annotate +24+0 "Green: the game. Red: another app, focused. Headless sway." \) -append overlay-placement.png
