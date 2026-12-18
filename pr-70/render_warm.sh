#!/usr/bin/env bash
# The three warm captures as PNGs; the legends' counts are read from each capture's tally line.
set -euo pipefail
cd "$(dirname "$0")"
t() { tail -1 "out/warm-$1.txt" | jq -r "$2"; }
python3 -I render_term.py out/warm-master.txt out/warm-before.svg "Before (master): gotg admin art warm --verbose" \
  "Real libretro server (404 tonight) and real GitHub. $(t master '"\(.deferred) of \(.catalog) deferred, \(.art) pictures"'); --verbose says nothing about why."
python3 -I render_term.py out/warm-branch.txt out/warm-after.svg "After: gotg admin art warm --verbose" \
  "Same games, same hosts. The server 404s, GitHub answers: $(t branch '"\(.art) pictures, \(.misses) real miss, \(.deferred) deferred"')."
python3 -I render_term.py out/warm-branch-no-github.txt out/warm-after-both-down.svg "After, GitHub unreachable too: gotg admin art warm --verbose" \
  "Both failing: $(t branch-no-github '"\(.deferred) deferred, \(.misses) misses"'). Still never a miss, and --verbose says why for each game."
for f in warm-before warm-after warm-after-both-down; do rsvg-convert out/$f.svg -o out/$f.png; done
grep -ho 'fill="#59636E">[^<]*' out/warm-*.svg
