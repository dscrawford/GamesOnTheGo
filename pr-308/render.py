"""Two terminal captures side by side: render.py <title> <legend> <before.log> <before title> <after.log> <after title> <red regex> <green regex> > out.svg"""
import re
import sys
from html import escape

title, legend, before, btitle, after, atitle, red, green = sys.argv[1:9]
COL, PAD, LH = 760, 20, 19
panels = [(btitle, open(before, errors="replace").read().rstrip("\n").split("\n")), (atitle, open(after, errors="replace").read().rstrip("\n").split("\n"))]
rows = max(len(lines) for _, lines in panels)
W, H = 2 * COL + 3 * PAD, 130 + rows * LH + PAD
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
       f'<rect width="{W}" height="{H}" fill="#14161a"/>',
       f'<text x="{PAD}" y="32" fill="#fff" font-size="19" font-family="DejaVu Sans" font-weight="bold">{escape(title)}</text>',
       f'<text x="{PAD}" y="56" fill="#b8bcc4" font-size="13" font-family="DejaVu Sans">{escape(legend)}</text>']
for n, (name, lines) in enumerate(panels):
    x = PAD + n * (COL + PAD)
    out.append(f'<rect x="{x}" y="72" width="{COL}" height="{H - 72 - PAD}" fill="#1e2127" rx="6"/>')
    out.append(f'<text x="{x + 12}" y="96" fill="{"#ff8a80" if n == 0 else "#9be28f"}" font-size="15" font-family="DejaVu Sans" font-weight="bold">{escape(name)}</text>')
    for i, line in enumerate(lines):
        fill = "#ff8a80" if re.search(red, line) else "#9be28f" if re.search(green, line) else "#d6d6d6"
        out.append(f'<text x="{x + 12}" y="{122 + i * LH}" fill="{fill}" xml:space="preserve">{escape(line[:92])}</text>')
out.append("</svg>")
print("\n".join(out))
