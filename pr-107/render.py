"""Before/after of PR #107 from the e2e's screenshots: render.py <before-dir> <after-dir> <out.svg>."""
import base64
import sys
from pathlib import Path

before, after, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
W, GAP, PAD = 560, 30, 30
ROWS = [
    # (before file, after file, crop y, crop h, before title, after title, legend)
    ("1-browse.png", "9-pad-browse.png", 0, 800,
     "Before: the library, pad in hand", "After: the pad has a place on the page",
     "A ring marks the focused tile (Right, then Down, from the first); the header says a controller is in use."),
    ("7-stream-chooser.png", "10-pad-chooser.png", 330, 470,
     "Before: the machine chooser needs a tap", "After: Down walks to a machine, A plays it",
     "Stream (A), then the machines; B closes the chooser and puts the focus back on Stream."),
    ("11-play.png", "11-pad-play.png", 680, 120,
     "Before: the play page's bar", "After: Play has the focus as soon as it is offered",
     "A starts the stream (held back from the game until released); B goes back to the game's page."),
]


def img(path, x, y, cy, ch):
    data = base64.b64encode(path.read_bytes()).decode()
    h = ch * W / 1100
    return (f'<svg x="{x}" y="{y}" width="{W}" height="{h}" viewBox="0 {cy} 1100 {ch}">'
            f'<image width="1100" height="800" href="data:image/png;base64,{data}"/></svg>'
            f'<rect x="{x}" y="{y}" width="{W}" height="{h}" fill="none" stroke="#2d333b"/>'), h


parts, y = [], PAD + 40
for b, a, cy, ch, tb, ta, legend in ROWS:
    parts.append(f'<text x="{PAD}" y="{y}" class="t">{tb}</text>')
    parts.append(f'<text x="{PAD + W + GAP}" y="{y}" class="t ok">{ta}</text>')
    y += 12
    s1, h = img(before / b, PAD, y, cy, ch)
    s2, _ = img(after / a, PAD + W + GAP, y, cy, ch)
    parts += [s1, s2]
    y += h + 26
    parts.append(f'<text x="{PAD}" y="{y}" class="l">{legend}</text>')
    y += 46
width = PAD * 2 + W * 2 + GAP
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y}">
<style>text{{font-family:DejaVu Sans;fill:#e6e8eb}} .t{{font-size:18px;font-weight:bold}} .ok{{fill:#5aa9ff}} .l{{font-size:14px;fill:#9aa3ad}}</style>
<rect width="100%" height="100%" fill="#14161a"/>
<text x="{PAD}" y="{PAD + 6}" style="font-size:22px;font-weight:bold">PR #107: a controller drives the site (mock server, fake standard pad)</text>
{"".join(parts)}
</svg>'''
out.write_text(svg)
