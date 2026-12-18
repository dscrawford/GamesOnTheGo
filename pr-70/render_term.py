"""A terminal capture (a text file) as a titled PNG-ready SVG."""
import html, sys, textwrap
from pathlib import Path
src, dst, title, legend = sys.argv[1:5]
W, LH, TOP = 900, 20, 84
COLS = (W - 68) // 8
lines = [w for line in Path(src).read_text().rstrip("\n").splitlines()
         for w in (textwrap.wrap(line, COLS, subsequent_indent="      ", drop_whitespace=False) or [""])]
H = TOP + LH * len(lines) + 40
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">',
     f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>',
     f'<text x="20" y="30" font-family="DejaVu Sans" font-size="18" font-weight="bold" fill="#1F2328">{html.escape(title)}</text>',
     f'<text x="20" y="52" font-family="DejaVu Sans" font-size="12" fill="#59636E">{html.escape(legend)}</text>',
     f'<rect x="20" y="64" width="{W-40}" height="{LH*len(lines)+24}" rx="6" fill="#1F2328"/>']
for i, line in enumerate(lines):
    color = "#8FD18F" if line.startswith("$") else "#E6E8EB"
    s.append(f'<text x="34" y="{TOP + 12 + i*LH}" font-family="DejaVu Sans Mono" font-size="13" fill="{color}" xml:space="preserve">{html.escape(line)}</text>')
s.append("</svg>")
Path(dst).write_text("\n".join(s))
