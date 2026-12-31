"""Before/after: where the split frame lands on the owner's three monitors, from the PR's fixture and code."""
import json, sys
from pathlib import Path
repo = Path(sys.argv[1]); out = Path(sys.argv[2])
sys.path.insert(0, str(repo))
from splitscreen import screen
fx = repo / "tests/fixtures"
tree = json.loads((fx / "sway-tree-three.json").read_text())
outs = [o for o in json.loads((fx / "sway-outputs-three.json").read_text()) if o["active"]]
parents = {9000: 8000, 8000: 5000, 5000: 4000, 4000: 1}
after = screen.pick_host_output(tree, outs, 9000, parents.get)
focused = next(o for o in outs if o["focused"])
picker = "DP-2"
S = 0.085; W = 1000; PH = 330
def panel(y0, title, frame_w, frame_h, frame_on, note, ok):
    g = [f'<text x="30" y="{y0+44}" font-size="34" font-weight="bold" fill="{"#1a7f37" if ok else "#b3261e"}">{title}</text>']
    for o in outs:
        r = o["rect"]; x = 30 + r["x"]*S; y = y0 + 70; w = r["width"]*S; h = r["height"]*S
        g.append(f'<rect x="{x}" y="{y}" width="{w-8}" height="{h}" fill="#eef1f5" stroke="#555" stroke-width="2"/>')
        lab = f'{o["name"]} {r["width"]}x{r["height"]}' + ("  (picker)" if o["name"] == picker else "") + ("  (focused)" if o["focused"] else "")
        g.append(f'<text x="{x+8}" y="{y+h+28}" font-size="20" fill="#333">{lab}</text>')
        if o["name"] == frame_on:
            fw, fh = frame_w*S, frame_h*S
            fx_ = x + (w-8-fw)/2
            g.append(f'<rect x="{fx_}" y="{y}" width="{fw}" height="{fh}" fill="{"#7fc8a9" if ok else "#f2a7a0"}" stroke="#222" stroke-width="2"/>')
            g.append(f'<text x="{fx_+fw/2}" y="{y+fh/2+8}" font-size="22" text-anchor="middle">split frame {frame_w}x{frame_h}</text>')
    g.append(f'<text x="30" y="{y0+PH-8}" font-size="24" fill="#333">{note}</text>')
    return "\n".join(g)
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{2*PH+20}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>']
svg.append(panel(0, "Before: sized for the focused monitor", focused["rect"]["width"], focused["rect"]["height"], picker,
                 f"Frame took {focused['name']}'s size; black bars on the picker's screen.", False))
svg.append(panel(PH+20, "After: fills the picker's monitor", after.width, after.height, after.name,
                 f"pick_host_output() on the PR's sway fixture → {after.name} {after.width}x{after.height}, full screen.", True))
svg.append("</svg>")
out.write_text("\n".join(svg))
