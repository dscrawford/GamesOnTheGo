"""Before/after terminal captures of scenario.py, rendered to one PNG."""
import html, sys
from pathlib import Path
here = Path(__file__).parent
W, LH, PAD = 1500, 19, 16
def colour(line):
    if line.startswith("ERROR"): return "#ff6b6b"
    if line.startswith("INFO"): return "#9aa5b1"
    if line.startswith("published:"): return "#7ee787"
    if line.startswith("summary:"): return "#f2cc60"
    return "#e6edf3"
blocks, y = [], PAD
for side, title in (("before", "Before (development): one attempt, both entries skipped"),
                    ("after", "After (PR #526): retried 1, 2, 4 s; Body Harvest lands, Bakugan still listed and counted")):
    lines = (here / f"{side}.txt").read_text().splitlines()
    h = (len(lines) + 2) * LH + PAD
    blocks.append(f'<rect x="{PAD}" y="{y}" width="{W-2*PAD}" height="{h}" rx="8" fill="#0d1117"/>')
    blocks.append(f'<text x="{PAD*2}" y="{y+LH+4}" fill="#58a6ff" font-weight="bold" font-size="16">{html.escape(title)}</text>')
    for i, line in enumerate(lines):
        blocks.append(f'<text x="{PAD*2}" y="{y+(i+2)*LH+8}" fill="{colour(line)}">{html.escape(line)}</text>')
    y += h + PAD
legend = "Legend: red = ERROR line gotg admin import lists, grey = INFO retry (not flagged), green = entries published, yellow = run summary."
blocks.append(f'<text x="{PAD}" y="{y+LH-4}" fill="#333" font-size="14">{html.escape(legend)}</text>')
y += LH + PAD
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans Mono" font-size="12.5"><rect width="100%" height="100%" fill="#f6f8fa"/>{"".join(blocks)}</svg>'
(here / "retries.svg").write_text(svg)
