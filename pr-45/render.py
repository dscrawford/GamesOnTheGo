"""Render the before/after terminal transcripts side by side as one PNG."""
import subprocess, sys, textwrap
from xml.sax.saxutils import escape

COLS, CH, LH, PAD = 92, 7.8, 17, 20
def lines(path):
    out = []
    for raw in open(path).read().rstrip("\n").split("\n"):
        raw = raw.replace("env-xboxseries-world_grand_theft_auto_vi-", "env-…vi-")
        out += textwrap.wrap(raw, COLS, subsequent_indent="    ", break_on_hyphens=False) or [""]
    return out

def colour(l):
    if l.startswith("$"): return "#8be9fd"
    if l.startswith("#"): return "#9aa0a6"
    if "error" in l or "refused" in l or "[exit 1]" in l: return "#ff6b6b"
    if "pushed generation" in l or "in step" in l: return "#f1fa8c"
    return "#e6e6e6"

panes = [("Before (master): the save behind the link is silently left out",
          "Push 'succeeds' and status says in step; the bundle holds only settings and logs.", lines(sys.argv[1])),
         ("After (fix/saves-symlink-skip): refused by name, then shared via savesOf",
          "The link fails push and status; savesOf pushes larp's set with the save.", lines(sys.argv[2]))]
w = PAD * 3 + 2 * COLS * CH
h = 90 + LH * max(len(p[2]) for p in panes) + PAD
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w:.0f}" height="{h}">',
       f'<rect width="100%" height="100%" fill="#1e1f22"/>']
for i, (title, legend, ls) in enumerate(panes):
    x = PAD + i * (COLS * CH + PAD)
    svg.append(f'<text x="{x}" y="30" font-family="DejaVu Sans" font-weight="bold" font-size="16" fill="#ffffff">{escape(title)}</text>')
    svg.append(f'<text x="{x}" y="52" font-family="DejaVu Sans" font-size="13" fill="#bbbbbb">{escape(legend)}</text>')
    for j, l in enumerate(ls):
        svg.append(f'<text x="{x}" y="{85 + j * LH}" font-family="DejaVu Sans Mono" font-size="13" fill="{colour(l)}" xml:space="preserve">{escape(l)}</text>')
svg.append("</svg>")
open("cmp.svg", "w").write("\n".join(svg))
subprocess.run(["rsvg-convert", "-o", sys.argv[3], "cmp.svg"], check=True)
