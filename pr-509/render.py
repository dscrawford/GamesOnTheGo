"""Render before.txt / after.txt as side-by-side terminal panels (SVG -> PNG)."""
import html
import subprocess
import sys

W, LH, PAD = 760, 19, 18
panels = [
    ("Before: development", "GTA VI builds: larp, vodka", open("before.txt").read().splitlines()),
    ("After: feat/xboxseries-darner (#509)", "darner added; wrapper, Proton and native checks", open("after.txt").read().splitlines()),
]
rows = max(len(p[2]) for p in panels)
H = 90 + rows * LH + PAD
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2 * W + 30}" height="{H}">',
       f'<rect width="100%" height="100%" fill="#f4f4f4"/>']
for i, (title, legend, lines) in enumerate(panels):
    x = 10 + i * (W + 10)
    out.append(f'<text x="{x}" y="26" font-family="DejaVu Sans" font-size="18" font-weight="bold">{html.escape(title)}</text>')
    out.append(f'<text x="{x}" y="48" font-family="DejaVu Sans" font-size="13" fill="#555">{html.escape(legend)}</text>')
    out.append(f'<rect x="{x}" y="60" width="{W}" height="{H - 70}" rx="6" fill="#1e1e1e"/>')
    for j, line in enumerate(lines):
        new = i == 1 and ("darner" in line or "b99f876b" in line) and not line.startswith("$")
        color = "#7ee787" if new else ("#79c0ff" if line.startswith("$") else "#d4d4d4")
        out.append(f'<text x="{x + 12}" y="{82 + j * LH}" font-family="DejaVu Sans Mono" font-size="13" '
                   f'fill="{color}" xml:space="preserve">{html.escape(line)}</text>')
out.append("</svg>")
open("darner.svg", "w").write("\n".join(out))
subprocess.run(["rsvg-convert", "darner.svg", "-o", sys.argv[1] if len(sys.argv) > 1 else "darner.png"], check=True)
