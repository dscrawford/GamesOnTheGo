"""Render two terminal captures side by side as a titled PNG (via SVG + rsvg-convert)."""
import subprocess, sys, html
out, title, legend = sys.argv[1:4]
panels = [(sys.argv[i], sys.argv[i+1]) for i in range(4, len(sys.argv), 2)]
CW, LH, PAD = 8.4, 18, 16
cols = []
for head, path in panels:
    lines = open(path).read().rstrip("\n").split("\n")
    w = max(len(l) for l in lines + [head]) * CW + 2 * PAD
    cols.append((head, lines, w))
H = 70 + max(len(c[1]) for c in cols) * LH + 60 + 40
W = sum(c[2] for c in cols) + PAD * (len(cols) + 1)
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H}" font-family="DejaVu Sans Mono" font-size="14">',
     f'<rect width="100%" height="100%" fill="#ffffff"/>',
     f'<text x="{PAD}" y="30" font-family="DejaVu Sans" font-size="20" font-weight="bold" fill="#111">{html.escape(title)}</text>',
     f'<text x="{PAD}" y="{H-14}" font-family="DejaVu Sans" font-size="14" fill="#444">{html.escape(legend)}</text>']
x = PAD
for head, lines, w in cols:
    s.append(f'<rect x="{x}" y="50" width="{w:.0f}" height="{len(lines)*LH+50}" rx="6" fill="#1e1e1e"/>')
    s.append(f'<text x="{x+PAD}" y="74" font-family="DejaVu Sans" font-weight="bold" fill="#ffd866">{html.escape(head)}</text>')
    for i, l in enumerate(lines):
        col = "#78dce8" if l.startswith("$") else ("#888" if l.startswith("#") else "#e6e6e6")
        if "libSDL3" in l and not l.startswith("$"): col = "#a9dc76"
        s.append(f'<text x="{x+PAD}" y="{96+i*LH}" fill="{col}" xml:space="preserve">{html.escape(l)}</text>')
    x += w + PAD
s.append("</svg>")
open(out.replace(".png", ".svg"), "w").write("\n".join(s))
subprocess.run(["rsvg-convert", out.replace(".png", ".svg"), "-o", out], check=True)
