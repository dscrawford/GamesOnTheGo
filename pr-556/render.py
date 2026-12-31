"""Render the before/after launch captures (pr/*.txt) as one stacked PNG-ready SVG."""
import html, sys, textwrap
W, FS, LH = 1100, 26, 36
panels = [
    ("NVIDIA desktop (RTX card beside a Ryzen iGPU)", "nvidia"),
    ("AMD Radeon RX 9070 XT, 16 GB, 2 GB in use", "amd"),
]
y, parts = 20, []
def text(x, yy, s, size=FS, weight="normal", fill="#e6edf3", family="DejaVu Sans Mono"):
    parts.append(f'<text x="{x}" y="{yy}" font-family="{family}" font-size="{size}" font-weight="{weight}" fill="{fill}">{html.escape(s)}</text>')
text(30, y + 34, "What a GTA VI (Darner) launch hands Darner", 34, "bold", family="DejaVu Sans"); y += 70
for title, key in panels:
    text(30, y + 30, title, 30, "bold", "#ffd866", "DejaVu Sans"); y += 50
    for side, label, colour in (("dev", "Before (development)", "#ff7b72"), ("branch", "After (this PR)", "#7ee787")):
        lines = []
        for raw in open(f"pr/{side}-{key}.txt").read().splitlines():
            lines += textwrap.wrap(raw, 66, subsequent_indent="    ") or [""]
        h = 54 + LH * len(lines) + 16
        parts.append(f'<rect x="20" y="{y}" width="{W-40}" height="{h}" rx="10" fill="#161b22" stroke="{colour}" stroke-width="3"/>')
        text(40, y + 38, label, 26, "bold", colour, "DejaVu Sans")
        for i, l in enumerate(lines):
            text(40, y + 54 + LH * (i + 1) - 8, l)
        y += h + 16
    y += 20
text(30, y + 10, "Captured by running each branch's real Darner preLaunch over a fake Steam and fake /sys/class/drm.", 20, fill="#8b949e", family="DejaVu Sans")
y += 40
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}"><rect width="100%" height="100%" fill="#0d1117"/>' + "".join(parts) + "</svg>"
open(sys.argv[1], "w").write(svg)
