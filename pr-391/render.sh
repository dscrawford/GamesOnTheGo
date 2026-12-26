#!/usr/bin/env bash
# PR #391 visual: PCSX2.ini keys env-ps2's preLaunch writes, development vs branch.
set -euo pipefail
F=$1
ek(){ grep -E "^\[EmuCore|VsyncQueueSize|vuThread" run-$1-$2/config/PCSX2/inis/PCSX2.ini || printf '(no [EmuCore/*] keys:\n PCSX2 defaults, queue 2, MTVU off)\n'; }
cell(){ printf '%s\n\n%s\n' "$3" "$(ek $1 $2)" > c.txt; magick -size 560x210 xc:'#1e1e1e' -fill "$4" -font $F -pointsize 19 -annotate +22+40 @c.txt $5; }
cell devtree desktop "Before (development), desktop" '#ccc' b1.png
cell devtree deck "Before (development), Deck" '#ccc' b2.png
cell GamesOnTheGo desktop "After (#391 c0f20a85), desktop" '#9f9' a1.png
cell GamesOnTheGo deck "After (#391 c0f20a85), Deck" '#9f9' a2.png
magick b1.png b2.png -append L.png; magick a1.png a2.png -append R.png
magick -size 1120x60 xc:'#2a2a2a' -fill white -font $F -pointsize 22 -gravity center -annotate +0+0 "PCSX2.ini written by a PS2 launch, every PS2 game" T.png
magick -size 1120x50 xc:'#2a2a2a' -fill '#aaa' -font $F -pointsize 14 -gravity center -annotate +0+0 "Real ps2.nix preLaunch from each tree, GOTG_MACHINE=desktop|deck, empty state. Per-game fixes stay PCSX2's GameDB." B.png
magick L.png R.png +append M.png; magick T.png M.png B.png -append pr391.png
