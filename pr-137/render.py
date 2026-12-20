"""Before/after board from the four phone screenshots (412x915 CSS px at 2x): render.py <dir> <out.svg>"""
import base64, sys
from pathlib import Path

d = Path(sys.argv[1])
W, H = 412, 915
panels = [
    ("before-detail.png", "Before: Chrono Trigger's page", "nds is unsupported: no Play, only the Nix line"),
    ("after-detail.png", "After: Chrono Trigger's page", "▶ Play in browser (experimental)"),
    ("before-play.png", "Before: /play/ for nds", "the player refuses and prints the launcher"),
    ("after-play.png", "After: /play/ for nds", "melonDS running homebrew (GodMode9i); buttons below"),
]
pad, top = 24, 70
out = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
       f'width="{4 * W + 5 * pad}" height="{H + top + 30}" font-family="DejaVu Sans">',
       '<rect width="100%" height="100%" fill="#1b1b1f"/>']
for i, (f, title, legend) in enumerate(panels):
    x = pad + i * (W + pad)
    data = base64.b64encode((d / f).read_bytes()).decode()
    colour = "#f08a8a" if title.startswith("Before") else "#8ae08a"
    out.append(f'<text x="{x}" y="28" fill="{colour}" font-size="18" font-weight="bold">{title}</text>')
    out.append(f'<text x="{x}" y="52" fill="#bbb" font-size="13">{legend}</text>')
    out.append(f'<image x="{x}" y="{top}" width="{W}" height="{H}" xlink:href="data:image/png;base64,{data}"/>')
    out.append(f'<rect x="{x}" y="{top}" width="{W}" height="{H}" fill="none" stroke="#555"/>')
out.append("</svg>")
Path(sys.argv[2]).write_text("\n".join(out))
