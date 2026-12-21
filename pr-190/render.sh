#!/usr/bin/env bash
# render.sh: the PR images from the captured outputs in /workspace/viz/pr*/.
set -euo pipefail
esc() { sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g'; }
cd /workspace/viz

# PR 190: the same raw gamescope states through master's gate and the branch's.
{
  n=$(wc -l < pr190/before.txt); h=$((130 + n*34 + 40))
  echo "<svg xmlns='http://www.w3.org/2000/svg' width='1000' height='$h' font-family='DejaVu Sans'>"
  echo "<rect width='100%' height='100%' fill='#fafafa'/>"
  echo "<text x='20' y='34' font-size='20' font-weight='bold'>Before / after: what holds the pads back (Steam gate, #190)</text>"
  echo "<text x='20' y='58' font-size='13' fill='#555'>Each row: a gamescope state held for its time, run through Gate::step on master (4403e4d) and on fix/steam-toast-hold.</text>"
  echo "<text x='20' y='100' font-size='15' font-weight='bold'>What Steam is doing</text><text x='560' y='100' font-size='15' font-weight='bold'>Before (master)</text><text x='780' y='100' font-size='15' font-weight='bold'>After (#190)</text>"
  i=0
  paste -d'|' pr190/before.txt pr190/after.txt | while IFS='|' read -r _ name before _ _ after; do
    y=$((130 + i*34)); i=$((i+1))
    want=$([[ $name == Quick* || $name == Steam\ button* ]] && echo hold || echo none)
    colour() { if [[ $1 == HOLDS* ]]; then [[ $want == hold ]] && echo '#1a7f37' || echo '#cf222e'; else [[ $want == none ]] && echo '#1a7f37' || echo '#cf222e'; fi; }
    echo "<text x='20' y='$y' font-size='14'>$(esc <<<"$name")</text>"
    echo "<text x='560' y='$y' font-size='14' fill='$(colour "$before")'>$before</text>"
    echo "<text x='780' y='$y' font-size='14' fill='$(colour "$after")'>$after</text>"
  done
  echo "<text x='20' y='$((h-16))' font-size='12' fill='#555'>Legend: green = right (only QAM and the Steam button should hold), red = wrong. Rows printed by an ignored test on each tree.</text>"
  echo "</svg>"
} > pr190/gate.svg

# PR 197: the bar window's map state against GAMESCOPE_EXTERNAL_OVERLAY, polled on Xvfb.
panel() { # file x title
  local y=110
  echo "<text x='$2' y='86' font-size='15' font-weight='bold'>$3</text>"
  grep -v gotg-killswitch "$1" | while read -r t w state rest; do
    if [[ $state != IsViewable ]]; then rest="$state $rest"; state=unmapped; fi
    atom=$([[ $rest == *"= 1"* ]] && echo "atom set" || echo "no atom")
    fill=$([[ $state == IsViewable && $atom == "no atom" ]] && echo '#cf222e' || echo '#1a7f37')
    echo "<text x='$2' y='$y' font-size='13' font-family='DejaVu Sans Mono' fill='$fill'>$t $w $state, $atom</text>"
    y=$((y+24))
  done
}
{
  echo "<svg xmlns='http://www.w3.org/2000/svg' width='1000' height='260' font-family='DejaVu Sans'>"
  echo "<rect width='100%' height='100%' fill='#fafafa'/>"
  echo "<text x='20' y='34' font-size='20' font-weight='bold'>Before / after: the bar's window under gamescope (#197)</text>"
  echo "<text x='20' y='58' font-size='13' fill='#555'>gotg-killswitch --paint on Xvfb :0 with GAMESCOPE_WAYLAND_DISPLAY set; window polled for map state and GAMESCOPE_EXTERNAL_OVERLAY.</text>"
  panel pr197/before.txt 20 "Before (master)"
  panel pr197/after.txt 520 "After (#197)"
  echo "<text x='20' y='244' font-size='12' fill='#555'>Legend: red = a full-screen window mapped on Steam's server that gamescope does not yet know is an overlay (focus can move to it).</text>"
  echo "</svg>"
} > pr197/map.svg

# PR 194: where the X calls run.
mkdir -p pr194
cat > pr194/threads.svg <<'SVG'
<svg xmlns='http://www.w3.org/2000/svg' width='1000' height='330' font-family='DejaVu Sans'>
<rect width='100%' height='100%' fill='#fafafa'/>
<text x='20' y='34' font-size='20' font-weight='bold'>Before / after: where the Steam watcher's X calls run (#194)</text>
<text x='20' y='58' font-size='13' fill='#555'>Nothing visible changes on screen; this shows what moved. Red = can wait on an X server.</text>
<text x='20' y='92' font-size='15' font-weight='bold'>Before (master)</text>
<rect x='20' y='105' width='440' height='150' rx='8' fill='#fff' stroke='#999'/>
<text x='36' y='130' font-size='14'>chord loop (exit chord, menu, seating)</text>
<text x='36' y='158' font-size='13' fill='#cf222e'>connect to every /tmp/.X11-unix socket (before loop)</text>
<text x='36' y='182' font-size='13' fill='#cf222e'>poll events → get_window_attributes / get_property</text>
<text x='36' y='206' font-size='13' fill='#cf222e'>…reply() waits if the server stops answering</text>
<text x='36' y='236' font-size='13'>Gate::step(reading)</text>
<text x='520' y='92' font-size='15' font-weight='bold'>After (#194)</text>
<rect x='520' y='105' width='440' height='70' rx='8' fill='#fff' stroke='#999'/>
<text x='536' y='130' font-size='14'>chord loop</text>
<text x='536' y='156' font-size='13' fill='#1a7f37'>copy latest Reading from each slot → Gate::step</text>
<rect x='520' y='195' width='440' height='60' rx='8' fill='#fff' stroke='#999'/>
<text x='536' y='218' font-size='14'>one thread per X server</text>
<text x='536' y='242' font-size='13' fill='#cf222e'>connect, wait_for_event, read props → publish</text>
<text x='20' y='292' font-size='13'>Test (ignored, needs Xvfb): watcher sees a STEAM_OVERLAY window with the input; Xvfb SIGSTOPped; 100 read() calls &lt; 50 ms. Passed.</text>
<text x='20' y='314' font-size='12' fill='#555'>Legend: a hung server now stalls only its own thread; the loop keeps the exit chord.</text>
</svg>
SVG
for s in pr190/gate pr194/threads pr197/map; do rsvg-convert -o $s.png $s.svg; done
