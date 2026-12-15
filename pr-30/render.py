"""Render out/<pr>-{before,after}.txt into a titled before/after terminal PNG."""
import subprocess, sys, textwrap
from xml.sax.saxutils import escape

pr, title, legend = sys.argv[1], sys.argv[2], sys.argv[3]
W, CH, LH, PAD, WRAP = 1200, 7.8, 17, 16, 145
RED, GREEN = "#f85149", "#3fb950"
BAD = ("unformatted", "would be reformatted", "not ok", "command not found", "404", "cannot download", "\n0")
GOOD = ("already formatted", "pass", "200", "load helper", "sha256-")

def lines(name):
    out = []
    for raw in open(f"out/{pr}-{name}.txt").read().rstrip().split("\n"):
        out += textwrap.wrap(raw, WRAP, subsequent_indent="    ", drop_whitespace=False) or [""]
    return out

def colour(l):
    if l.startswith("$"):
        return "#79c0ff"
    if any(b in l for b in ("unformatted", "would be reformatted", "not ok", "command not found", "404", "cannot download")) or l.strip() == "0":
        return RED
    if l.lstrip().startswith("-"):
        return RED
    if l[:3].strip().isdigit() and "+" in l[:6]:
        return GREEN
    if any(g in l for g in GOOD):
        return GREEN
    return "#c9d1d9"

body, y = [], 40
body.append(f'<text x="{PAD}" y="26" font-size="18" font-weight="bold" fill="#e6edf3">{escape(title)}</text>')
for name, label, accent in (("before", "Before: master", RED), ("after", "After: this PR", GREEN)):
    ls = lines(name)
    h = len(ls) * LH + 44
    body.append(f'<rect x="{PAD}" y="{y}" width="{W-2*PAD}" height="{h}" rx="6" fill="#0d1117" stroke="{accent}" stroke-width="2"/>')
    body.append(f'<text x="{PAD+12}" y="{y+22}" font-size="15" font-weight="bold" fill="{accent}">{label}</text>')
    for i, l in enumerate(ls):
        body.append(f'<text x="{PAD+12}" y="{y+44+i*LH}" font-family="DejaVu Sans Mono" font-size="13" fill="{colour(l)}" xml:space="preserve">{escape(l)}</text>')
    y += h + 14
body.append(f'<text x="{PAD}" y="{y+12}" font-size="13" fill="#8b949e">{escape(legend)}</text>')
H = y + 26
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="#161b22"/>{"".join(body)}</svg>'
open(f"out/pr-{pr}.svg", "w").write(svg)
subprocess.run(["rsvg-convert", f"out/pr-{pr}.svg", "-o", f"out/pr-{pr}.png"], check=True)
