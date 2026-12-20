"""Render the 'Upstream pins' table of docs/ports.md as a PNG."""
import html, re, subprocess, sys
src, out = sys.argv[1:3]
text = open(src).read().split("## Upstream pins", 1)[1]
rows = [l for l in text.splitlines() if l.startswith("|") and not l.startswith("|---")]
cells = [[re.sub(r"[`*]", "", c).strip() for c in r.strip("|").split("|")] for r in rows]
cells = [[c[0], c[2], c[3], c[4]] for c in cells]  # drop the game-id column for width
CW, LH, PAD = 7.6, 24, 12
widths = [max(len(r[i]) for r in cells) * CW + 2 * PAD for i in range(4)]
W, H = sum(widths) + 2 * PAD, 60 + LH * len(cells) + 50
colour = lambda v: "#2e7d32" if v.startswith("Current") else "#1565c0" if v.startswith("Bumped") else "#c62828" if v.startswith("Not") else "#666"
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H}" font-family="DejaVu Sans" font-size="13">',
     '<rect width="100%" height="100%" fill="#fff"/>',
     f'<text x="{PAD}" y="28" font-size="19" font-weight="bold">After: docs/ports.md, "Upstream pins" ({len(cells)-1} rows; before, the section did not exist)</text>']
for j, r in enumerate(cells):
    y = 50 + j * LH
    if j == 0: s.append(f'<rect x="{PAD}" y="{y}" width="{sum(widths):.0f}" height="{LH}" fill="#eee"/>')
    elif j % 2 == 0: s.append(f'<rect x="{PAD}" y="{y}" width="{sum(widths):.0f}" height="{LH}" fill="#f7f7f7"/>')
    x = PAD
    for i, c in enumerate(r):
        fill = colour(c) if i == 3 and j else "#111"
        bold = ' font-weight="bold"' if j == 0 or (i == 3 and not c.startswith("Current")) else ""
        s.append(f'<text x="{x+PAD}" y="{y+17}" fill="{fill}"{bold}>{html.escape(c)}</text>')
        x += widths[i]
s.append(f'<text x="{PAD}" y="{H-14}" fill="#444">Green: already on upstream latest. Blue: bumped in this card&#39;s PRs. Red: needs its own card (ACGC 1.0 / Nookery). Grey: another card owns it.</text>')
s.append("</svg>")
open(out[:-4] + ".svg", "w").write("\n".join(s))
subprocess.run(["rsvg-convert", out[:-4] + ".svg", "-o", out], check=True)
