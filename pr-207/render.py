"""Render terminal captures as titled before/after panels: render.py OUT.png TITLE PANEL... (PANEL = heading|legend|file|bad/good)."""
import html, subprocess, sys
out, title, *panels = sys.argv[1:]
CW, LH, PAD = 7.8, 17, 18
cols = []
for p in panels:
    head, legend, path, tone = p.split("|")
    cols.append((head, legend, open(path).read().rstrip("\n").splitlines(), tone))
widths = [max(60, max(len(l) for l in c[2]) + 2, len(c[0]) * 1.25, len(c[1])) * CW + 2 * PAD for c in cols]
rows = max(len(c[2]) for c in cols)
H = 70 + 60 + rows * LH + 2 * PAD + 20
W = sum(widths) + 20 * (len(cols) + 1)
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}" font-family="DejaVu Sans">',
     f'<rect width="100%" height="100%" fill="#f6f7f9"/>',
     f'<text x="20" y="38" font-size="22" font-weight="bold" fill="#1f2328">{html.escape(title)}</text>']
x = 20
for (head, legend, lines, tone), w in zip(cols, widths):
    accent = {"bad": "#c62828", "good": "#2e7d32"}.get(tone, "#1565c0")
    s.append(f'<rect x="{x}" y="60" width="{w:.0f}" height="{H-80:.0f}" rx="8" fill="#0d1117" stroke="{accent}" stroke-width="3"/>')
    s.append(f'<text x="{x+PAD}" y="88" font-size="17" font-weight="bold" fill="{accent}" style="filter:brightness(1.6)">{html.escape(head)}</text>')
    s.append(f'<text x="{x+PAD}" y="110" font-size="12.5" fill="#9aa4b2">{html.escape(legend)}</text>')
    for i, line in enumerate(lines):
        fill = "#7ee787" if line.startswith(("ok", "HTTP 200")) else "#ff7b72" if line.startswith(("FAIL", "HTTP 4", "HTTP 5", "E ", "FAILED")) else "#79c0ff" if line.startswith("$") else "#e6edf3"
        s.append(f'<text x="{x+PAD}" y="{138 + i*LH}" font-size="13" font-family="DejaVu Sans Mono" fill="{fill}" xml:space="preserve">{html.escape(line)}</text>')
    x += w + 20
s.append("</svg>")
svg = out.rsplit(".", 1)[0] + ".svg"
open(svg, "w").write("\n".join(s))
subprocess.run(["rsvg-convert", "-o", out, svg], check=True)
