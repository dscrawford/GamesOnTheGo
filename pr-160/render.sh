#!/usr/bin/env bash
# Renders before/after of what gotg-killswitch watches for Steam, from the real sources.
set -euo pipefail
repo=$1 out=$2
atoms() { grep -oE 'b"[A-Z_]+"' | tr -d 'b"' | tr '\n' ' '; }
before=$(git -C "$repo" show master:rust/crates/gotg-killswitch/src/steam_overlay_x11.rs | atoms)
after=$(atoms < "$repo/rust/crates/gotg-killswitch/src/steam_overlay_x11.rs")
upb=$(git -C "$repo" show master:rust/crates/gotg-killswitch/src/steam_overlay.rs | grep -c 'STEAM_APP' || true)
upa=$(grep -c 'focused_app == Some(STEAM_APP)' "$repo/rust/crates/gotg-killswitch/src/steam_overlay.rs")
box() { # x title displays atoms colour menu
  local x=$1 title=$2 disp=$3 list=$4 menu=$5 y=150
  echo "<text x='$((x+20))' y='60' font-size='26' font-weight='bold'>$title</text>"
  echo "<text x='$((x+20))' y='100' font-size='18'>X displays watched: $disp</text>"
  echo "<text x='$((x+20))' y='130' font-size='18'>Properties read ($(wc -w <<<"$list")):</text>"
  for a in $list; do
    col='#333'; case " $before " in *" $a "*) ;; *) col='#d0006f';; esac
    echo "<text x='$((x+40))' y='$((y+=30))' font-size='18' font-family='DejaVu Sans Mono' fill='$col'>$a</text>"
  done
  echo "<text x='$((x+20))' y='370' font-size='18'>Steam button (Steam's menu, app 769):</text>"
  echo "<text x='$((x+40))' y='400' font-size='20' font-weight='bold' fill='$6'>$menu</text>"
}
{
echo "<svg xmlns='http://www.w3.org/2000/svg' width='1200' height='480' font-family='DejaVu Sans'><rect width='100%' height='100%' fill='white'/>"
box 0 "Before: master" "the game's DISPLAY only (:1 on a Deck)" "$before" "not seen; presses reach the game" '#b00020'
echo "<line x1='600' y1='20' x2='600' y2='430' stroke='#999'/>"
box 600 "After: fix/steam-menu-holds-pads" "DISPLAY + gamescope's first (:0, Steam's)" "$after" "$([ "$upa" -gt 0 ] && echo 'up: every seat held back' || echo '??')" '#00796b'
echo "<text x='20' y='460' font-size='16' fill='#555'>Legend: pink = property newly read. Lists: NAMES in steam_overlay_x11.rs per branch. Rules on Steam's app id: before $upb, after $upa.</text>"
echo "</svg>"
} > "$out.svg"
rsvg-convert "$out.svg" -o "$out.png"
