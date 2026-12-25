#!/usr/bin/env bash
# Before/after of the n64 Mario Party tiles, from the live catalog and the PR branch's files.
set -euo pipefail
repo=/workspace/GamesOnTheGo art=/workspace/art cat=/workspace/viz/catalog.json
F=$(nix eval --raw nixpkgs#dejavu_fonts)/share/fonts/truetype/DejaVuSans.ttf
FB=${F%.ttf}-Bold.ttf
tile() { # $1 image, $2 title, $3 caption, $4 out
  magick "$1" -resize 360x270 -background '#1b1b1f' -gravity center -extent 360x270 \
    \( -size 360x70 xc:'#1b1b1f' -font "$FB" -pointsize 20 -fill white -gravity north -annotate +0+8 "$2" \
       -font "$F" -pointsize 15 -fill '#9a9aa5' -annotate +0+40 "$3" \) -append "$4"
}
mapfile -t ids < <(jq -r '.games[]|select(.platform=="n64" and (.id|test("^usa\\.mario_party(_[23])?$")))|.id' "$cat")
before=()
for id in "${ids[@]}"; do
  title=$(jq -r --arg id "$id" '.games[]|select(.platform=="n64" and .id==$id)|.title' "$cat")
  n=${title#Mario Party}; n=${n# }
  img="$art/Mario_Party${n:+_$n}_(USA).png"
  tile "$img" "$title" "n64/$id · single_file" "t-$id.png"; before+=("t-$id.png")
done
ttitle=$(python3 -c 'import yaml,sys;print(yaml.safe_load(open(sys.argv[1]))["n64/usa.mario_party_trinity"]["title"])' "$repo/src/gotg/indexer/composites.yaml")
tile "$repo/src/client/steam/art/n64/usa.mario_party_trinity.jpg" "$ttitle" "n64/usa.mario_party_trinity · composite" t-trinity.png
row() { local out=$1 head=$2 legend=$3; shift 3
  magick "$@" +append -bordercolor '#121214' -border 12 \( -size 1x1 xc:none \) -delete 1 row.png
  w=$(magick identify -format %w row.png)
  magick \( -size ${w}x56 xc:'#121214' -font "$FB" -pointsize 26 -fill white -gravity west -annotate +16+0 "$head" \) row.png \
    \( -size ${w}x40 xc:'#121214' -font "$F" -pointsize 16 -fill '#9a9aa5' -gravity west -annotate +16+0 "$legend" \) -append "$out"
}
row before.png "Before: Mario Party on GOTG (n64)" "${#before[@]} catalog entries, one ROM each; the MP1+2+3 Combo is only a variant of MP3" "${before[@]}"
row after.png "After: + Mario Party Trinity, its own tile" "$((${#before[@]}+1)) entries; Trinity has no file of its own and is built from the ${#before[@]} it requires" "${before[@]}" t-trinity.png
magick before.png after.png -background '#121214' -gravity west -append tiles.png
