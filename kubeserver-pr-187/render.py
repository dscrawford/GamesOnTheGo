"""Render side-by-side terminal panels to SVG: render.py spec.json out.svg."""
import json
import sys
from xml.sax.saxutils import escape

spec = json.load(open(sys.argv[1]))
CW, LH, PAD = 7.8, 17, 16
panels = spec["panels"]
cols = [max([len(p["title"])] + [len(l) for l in p["lines"]]) for p in panels]
widths = [min(c, 110) * CW + 2 * PAD for c in cols]
rows = max(len(p["lines"]) for p in panels)
H = 70 + rows * LH + 60
W = sum(widths) + PAD * (len(panels) + 1)
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
       f'<rect width="100%" height="100%" fill="#f4f4f2"/>',
       f'<text x="{PAD}" y="24" font-family="DejaVu Sans" font-size="17" font-weight="bold">{escape(spec["heading"])}</text>']
x = PAD
for p, w in zip(panels, widths):
    out.append(f'<rect x="{x}" y="38" width="{w:.0f}" height="{H - 38 - 44}" rx="6" fill="#1e1f22"/>')
    out.append(f'<text x="{x + PAD}" y="60" fill="{p.get("color", "#ffd479")}" font-weight="bold">{escape(p["title"])}</text>')
    for i, line in enumerate(p["lines"]):
        color = "#e6e6e6"
        for key, c in spec.get("colors", {}).items():
            if key in line:
                color = c
        out.append(f'<text x="{x + PAD}" y="{84 + i * LH}" fill="{color}" xml:space="preserve">{escape(line[:110])}</text>')
    x += w + PAD
out.append(f'<text x="{PAD}" y="{H - 16}" font-family="DejaVu Sans" font-size="13" fill="#333">{escape(spec["legend"])}</text>')
out.append("</svg>")
open(sys.argv[2], "w").write("\n".join(out))
