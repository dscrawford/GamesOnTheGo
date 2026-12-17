"""Render before.txt / after.txt (from capture.sh) side by side as an SVG."""
import sys
from xml.sax.saxutils import escape

before, after, out = sys.argv[1:4]
CW, LH, PAD = 7.8, 17, 16


def panel(x, title, legend, lines, colour, width):
    h = PAD * 2 + 44 + LH * len(lines)
    parts = [
        f'<rect x="{x}" y="60" width="{width}" height="{h}" rx="8" fill="#1e1f24" stroke="{colour}" stroke-width="2"/>',
        f'<text x="{x + PAD}" y="88" fill="{colour}" font-size="17" font-weight="bold">{escape(title)}</text>',
        f'<text x="{x + PAD}" y="106" fill="#9aa0aa" font-size="12">{escape(legend)}</text>',
    ]
    for i, line in enumerate(lines):
        fill = "#e8e8e8"
        if line.startswith("$ "):
            fill = "#8fd18f"
        elif line.startswith("---"):
            fill = "#d9b86a"
        parts.append(
            f'<text x="{x + PAD}" y="{130 + i * LH}" fill="{fill}" xml:space="preserve">{escape(line).replace(" ", "\u00a0")}</text>'
        )
    return parts, h


b = open(before).read().rstrip("\n").split("\n")
a = open(after).read().rstrip("\n").split("\n")
wb = int(max(map(len, b)) * CW + PAD * 2)
wa = int(max(map(len, a)) * CW + PAD * 2)
pb, hb = panel(20, "Before: master", "bare `sunshine` on PATH, default.target, written into the person's own Sunshine apps",
               b, "#e07a6a", wb)
pa, ha = panel(40 + wb, "After: feat/stream-personal-host",
               "backend from the library, units follow the desktop session, GOTG's own Sunshine, status",
               a, "#6ac08f", wa)
W, H = 60 + wb + wa, 80 + max(hb, ha)
svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
    f'<rect width="{W}" height="{H}" fill="#121317"/>',
    '<text x="20" y="38" fill="#ffffff" font-size="20" font-family="DejaVu Sans" font-weight="bold">'
    "gotg stream host on the same machine (real GOTG service; systemctl, nix, lspci, swaymsg recorded)</text>",
    *pb,
    *pa,
    "</svg>",
]
open(out, "w").write("\n".join(svg))
