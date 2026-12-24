"""Before/after terminal panels for GamesOnTheGo #332, from captured command output."""

import html
import subprocess
import sys
from pathlib import Path

here = Path(__file__).parent
CHAR_W, LINE_H, PAD = 8.4, 19, 18


def panel(title, legend, lines, accent):
    wrapped = []
    for line in lines:
        while len(line) > 140:
            cut = line.rfind(" ", 60, 140)
            cut = cut if cut > 0 else 140
            wrapped.append(line[:cut])
            line = "    " + line[cut:].lstrip()
        wrapped.append(line)
    width = int(max(150, max(len(x) for x in wrapped)) * CHAR_W + 2 * PAD)
    height = int(len(wrapped) * LINE_H + 2 * PAD + 58)
    rows = []
    for i, line in enumerate(wrapped):
        colour = "#7fd7ff" if line.startswith("$") else "#8a93a6" if line.startswith("#") else "#e6e6e6"
        if "HTTP error 401" in line or "rel=\"immutable\"" in line or "tarball+" in line and not line.startswith("$"):
            colour = accent
        y = PAD + 58 + i * LINE_H
        rows.append(f'<text x="{PAD}" y="{y}" fill="{colour}">{html.escape(line)}</text>')
    return f"""<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{height}">
<rect width="100%" height="100%" fill="#1d2129"/>
<text x="{PAD}" y="28" fill="#ffffff" font-family="DejaVu Sans" font-size="18" font-weight="bold">{html.escape(title)}</text>
<text x="{PAD}" y="50" fill="#aab2c0" font-family="DejaVu Sans" font-size="13">{html.escape(legend)}</text>
<g font-family="DejaVu Sans Mono" font-size="14">{"".join(rows)}</g>
</svg>"""


for name, title, legend, accent in (
    ("before", "Before: GOTG is fetched from GitHub",
     "The template, install.sh and the admin page's one-liner at ea1c3644 (development).", "#ff8a80"),
    ("after", "After: GOTG is fetched from the server, with the GOTG token",
     "Real output: gotg-proxy from this branch on localhost, Nix 2.35; highlighted lines are the new behaviour.",
     "#9be59b"),
):
    svg = here / f"{name}.svg"
    svg.write_text(panel(title, legend, (here / f"{name}.txt").read_text().splitlines(), accent))
    subprocess.run(["rsvg-convert", "-o", str(here / f"{name}.png"), str(svg)], check=True)
sys.exit(0)
