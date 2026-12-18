"""Render before.txt / after.txt (demo.sh's output) side by side as terminal panels."""
import html
import sys
from pathlib import Path

here = Path(sys.argv[1] if len(sys.argv) > 1 else ".")
panels = [
    ("Before (master): gotg stream undo after a Quit", (here / "before.txt").read_text().splitlines()),
    ("After (PR #93): gotg stream undo after a Quit", (here / "after.txt").read_text().splitlines()),
]
CH, LH, PAD, TOP = 8.4, 19, 16, 64
cols = max(len(line) for _, lines in panels for line in lines)
pw = int(cols * CH + 2 * PAD)
rows = max(len(lines) for _, lines in panels)
ph = TOP + rows * LH + PAD + 8
W, H = pw * 2 + 3 * PAD, ph + 78


def colour(line: str) -> str:
    if line.startswith("$"):
        return "#8be9fd"
    if line.startswith("#"):
        return "#9aa0a6"
    if line.startswith("warning"):
        return "#ffb86c"
    if line.startswith("(nothing"):
        return "#50fa7b"
    if line.strip()[:1].isdigit():
        return "#ff6e6e"
    return "#e6e6e6"


out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">',
       f'<rect width="{W}" height="{H}" fill="#f4f4f6"/>']
for i, (title, lines) in enumerate(panels):
    x = PAD + i * (pw + PAD)
    out.append(f'<rect x="{x}" y="{PAD}" width="{pw}" height="{ph}" rx="8" fill="#1e1f24"/>')
    out.append(f'<text x="{x + PAD}" y="{PAD + 30}" font-size="15" font-weight="bold" '
               f'fill="#ffffff" font-family="DejaVu Sans">{html.escape(title)}</text>')
    for j, line in enumerate(lines):
        y = PAD + TOP + j * LH
        out.append(f'<text x="{x + PAD}" y="{y}" font-size="14" fill="{colour(line)}" '
                   f'xml:space="preserve">{html.escape(line)}</text>')
left = sum(1 for line in panels[0][1] if line.strip()[:1].isdigit())
legend = (f"Legend: one streamed session (s4127) ended by Moonlight's Quit. Before, {left} of its processes "
          "outlive it (red); after, undo TERMs them and KILLs the one deaf to TERM (amber). Grace 2 s here, 10 s live.")
out.append(f'<text x="{PAD}" y="{H - 30}" font-size="14" fill="#333" font-family="DejaVu Sans">'
           f'{html.escape(legend)}</text>')
out.append("</svg>")
(here / "quit-leftovers.svg").write_text("\n".join(out))
