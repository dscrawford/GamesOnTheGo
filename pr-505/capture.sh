#!/usr/bin/env bash
# For each xboxseries env: drv hash and the WINE audio exports its gotg-play carries.
cd "$1"
for a in env-xboxseries env-xboxseries-world_grand_theft_auto_vi-larp env-xboxseries-world_grand_theft_auto_vi-vodka; do
  d=$(nix eval --raw ".#$a.drvPath")
  play=$(nix derivation show "$d" | jq -r '..|objects|select(has("inputs"))|.inputs.drvs|keys[]' | grep gotg-play)
  w=$(nix derivation show "/nix/store/$play" | jq -r '..|strings' | grep -o 'export WINE[A-Z_]*=[^ ]*' | grep -v WINEPREFIX | sort -u | tr '\n' ' ')
  printf '%-48s %s  %s\n' "$a" "$(basename "$d" | cut -c1-8)" "${w:-(no WINE audio env -> winepulse)}"
done
