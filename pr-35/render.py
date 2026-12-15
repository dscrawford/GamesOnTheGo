"""Render two terminal captures side by side as an SVG: Before | After."""

import sys
from xml.sax.saxutils import escape

before_file, after_file, out, title_b, title_a, legend = sys.argv[1:7]
CHAR_W, LINE_H, PAD, TOP = 8.4, 19, 18, 64


def lines(path):
    return [ln.rstrip("\n").replace("\t", "    ") for ln in open(path, encoding="utf-8")]


panels = [(title_b, lines(before_file), "#c0392b"), (title_a, lines(after_file), "#27ae60")]
width = max(len(ln) for _, ls, _ in panels for ln in ls) * CHAR_W + 2 * PAD
height = TOP + max(len(ls) for _, ls, _ in panels) * LINE_H + PAD + 34
W = 2 * width + 3 * PAD
H = height + PAD

svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W:.0f}" height="{H:.0f}">',
    f'<rect width="100%" height="100%" fill="#f4f4f4"/>',
]
for i, (title, ls, colour) in enumerate(panels):
    x = PAD + i * (width + PAD)
    svg.append(f'<rect x="{x}" y="{PAD}" width="{width}" height="{height - PAD - 34}" rx="8" fill="#1e1e1e"/>')
    svg.append(f'<rect x="{x}" y="{PAD}" width="{width}" height="34" rx="8" fill="{colour}"/>')
    svg.append(
        f'<text x="{x + PAD}" y="{PAD + 23}" font-family="DejaVu Sans" font-weight="bold" '
        f'font-size="16" fill="white">{escape(title)}</text>'
    )
    for j, ln in enumerate(ls):
        fill = "#9cdcfe" if ln.startswith("$ ") else "#e0e0e0"
        svg.append(
            f'<text x="{x + PAD}" y="{TOP + PAD + j * LINE_H}" font-family="DejaVu Sans Mono" '
            f'font-size="14" fill="{fill}" xml:space="preserve">{escape(ln)}</text>'
        )
svg.append(
    f'<text x="{PAD}" y="{H - PAD - 4}" font-family="DejaVu Sans" font-size="14" fill="#333">{escape(legend)}</text>'
)
svg.append("</svg>")
open(out, "w", encoding="utf-8").write("\n".join(svg))
