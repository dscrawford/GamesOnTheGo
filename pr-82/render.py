"""render.py <title> <legend> <before.txt> <after.txt> <out.svg>: two terminal captures side by side."""
import html
import sys

title, legend, before, after, out = sys.argv[1:6]
panels = [("Before: master", open(before).read().rstrip("\n").split("\n")),
          ("After: this PR", open(after).read().rstrip("\n").split("\n"))]
CW, LH, PAD = 7.8, 18, 16
width = max(len(line) for _, lines in panels for line in lines) * CW + 2 * PAD
rows = max(len(lines) for _, lines in panels)
W, H = 2 * width + 3 * PAD, 90 + rows * LH + 2 * PAD + 40
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}" font-family="DejaVu Sans Mono">',
       f'<rect width="100%" height="100%" fill="#f4f4f2"/>',
       f'<text x="{PAD}" y="30" font-family="DejaVu Sans" font-size="20" font-weight="bold">{html.escape(title)}</text>',
       f'<text x="{PAD}" y="54" font-family="DejaVu Sans" font-size="13" fill="#444">{html.escape(legend)}</text>']
for i, (head, lines) in enumerate(panels):
    x = PAD + i * (width + PAD)
    other = set(panels[1 - i][1])
    svg.append(f'<text x="{x}" y="82" font-family="DejaVu Sans" font-size="15" font-weight="bold">{head}</text>')
    svg.append(f'<rect x="{x}" y="92" width="{width:.0f}" height="{rows * LH + 2 * PAD}" rx="6" fill="#1e1f24"/>')
    for j, line in enumerate(lines):
        new = i == 1 and line not in other and line.strip()
        colour = "#8fd18f" if new else ("#9ab3ff" if line.startswith("$") else "#e6e6e6")
        y = 92 + PAD + 12 + j * LH
        if new:
            svg.append(f'<rect x="{x + 4}" y="{y - 13}" width="{width - 8:.0f}" height="{LH}" fill="#2c4a2c"/>')
        svg.append(f'<text x="{x + PAD}" y="{y}" font-size="13" fill="{colour}" xml:space="preserve">{html.escape(line)}</text>')
svg.append(f'<text x="{PAD}" y="{H - 16:.0f}" font-family="DejaVu Sans" font-size="12" fill="#555">Green: lines only the PR branch prints. Run from the repo\'s real scripts at each commit (capture*.sh).</text>')
svg.append("</svg>")
open(out, "w").write("\n".join(svg))
