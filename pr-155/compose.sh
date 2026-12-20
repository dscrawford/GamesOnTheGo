#!/bin/sh
set -e
title() { magick "$1" -gravity north -background "#0d1117" -fill white -font /nix/store/nq6mpmxaqgkr374a3sxhlf1h9jsy2rgh-dejavu-fonts-2.37/share/fonts/truetype/DejaVuSans-Bold.ttf -pointsize 22 -splice 0x44 -annotate +0+10 "$2" "$3"; }
magick panel.png -crop 1280x460+0+0 +repage c-panel.png
title c-before.png "Before: the menu over a streamed game, no Stream row" t-before.png
title c-row.png "After: a Stream row while this machine streams" t-row.png
title c-panel.png "After: the Stream section, what is in effect on top" t-panel.png
title c-sharp.png "After: Sharp picked mid-game says it waits for the next stream" t-sharp.png
title c-suggest.png "After: auto-balance suggests a lower preset" t-suggest.png
title c-stepped.png "After: Auto stepped down by itself (the bar)" t-stepped.png
magick \( t-before.png t-row.png +append \) \( t-panel.png t-sharp.png +append \) \( t-suggest.png t-stepped.png +append \) -append grid-all.png
magick grid-all.png +repage -resize 1600x -gravity south -background "#0d1117" -fill "#aabbcc" -font /nix/store/nq6mpmxaqgkr374a3sxhlf1h9jsy2rgh-dejavu-fonts-2.37/share/fonts/truetype/DejaVuSans-Bold.ttf -pointsize 16 -splice 0x34 -annotate +0+8 "gotg-killswitch --paint (PR branch) over headless sway 1280x800, captured with grim; words from stream.json/stats.json as the client writes them" overlay-stream.png
