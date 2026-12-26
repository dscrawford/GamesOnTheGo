"""Render before/after terminal captures to one PNG: term.py out.png title legend red_re green_re before_title before.txt after_title after.txt."""
import re, sys
from html import escape
out, title, legend, red, green = sys.argv[1:6]
panels = [(sys.argv[i], open(sys.argv[i + 1]).read().rstrip("\n").split("\n")) for i in (6, 8)]
cw, lh, pad = 9.6, 22, 24
width = int(max(len(l) for _, ls in panels for l in ls + [title, legend]) * cw + 2 * pad + 20)
y, body = 56, []
body.append(f'<text x="{pad}" y="36" font-size="22" font-weight="bold" fill="#e6e6e6">{escape(title)}</text>')
for head, lines in panels:
    y += 18
    body.append(f'<text x="{pad}" y="{y}" font-size="18" font-weight="bold" fill="#c8c8c8">{escape(head)}</text>')
    y += 10
    h = len(lines) * lh + 16
    body.append(f'<rect x="{pad}" y="{y}" width="{width - 2 * pad}" height="{h}" rx="6" fill="#111317" stroke="#3a3d44"/>')
    for i, l in enumerate(lines):
        c = "#9aa0a6" if l.startswith(("$", "#")) else "#d0d0d0"
        if red and re.search(red, l): c = "#f28b82"
        if green and re.search(green, l): c = "#81c995"
        body.append(f'<text x="{pad + 10}" y="{y + 24 + i * lh}" fill="{c}" xml:space="preserve">{escape(l)}</text>')
    y += h + 14
y += 10
body.append(f'<text x="{pad}" y="{y}" font-size="15" fill="#9aa0a6">{escape(legend)}</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y + 20}" font-family="DejaVu Sans Mono" font-size="16"><rect width="100%" height="100%" fill="#18191d"/>{"".join(body)}</svg>'
open(out.replace(".png", ".svg"), "w").write(svg)
