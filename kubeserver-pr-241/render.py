"""Render before.txt / after.txt (captured from each rev's real service) side by side."""
import html, sys
W, LH, PAD = 760, 18, 16
def panel(x, title, color, path):
    lines = []
    for l in open(path).read().splitlines():
        while len(l) > 84: lines.append(l[:84]); l = "  " + l[84:]
        lines.append(l)
    out = [f'<rect x="{x}" y="50" width="{W}" height="{len(lines)*LH+2*PAD}" fill="#1e1e1e" rx="6"/>',
           f'<text x="{x}" y="40" font-size="17" font-weight="bold" fill="{color}">{html.escape(title)}</text>']
    for i, l in enumerate(lines):
        c = "#ff6b6b" if l.startswith("404") else "#6bd96b" if l.startswith("200") else "#9cdcfe" if l.startswith("$") else "#ddd"
        out.append(f'<text x="{x+PAD}" y="{50+PAD+12+i*LH}" font-size="13" fill="{c}" xml:space="preserve">{html.escape(l)}</text>')
    return out, len(lines)*LH + 2*PAD + 50
a, ha = panel(20, "Before: live gotg-web db918403 (public listener)", "#c0392b", "before.txt")
b, hb = panel(W+40, "After: master 261ab6fa, the image PR #241 pins", "#27ae60", "after.txt")
H = max(ha, hb) + 40
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2*W+60}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#fff"/>', *a, *b,
       f'<text x="20" y="{H-12}" font-size="13" fill="#333" font-family="DejaVu Sans">Legend: one signed-in admin session sends the same three requests to each rev\'s real service (tests/service harness, public listener); red 404 = the Admin tab error, green 200 = it works.</text>', '</svg>']
open(sys.argv[1], "w").write("\n".join(svg))
