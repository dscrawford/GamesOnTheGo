"""Side-by-side SVG of before/after; counts come from the runs' files."""
import base64
from pathlib import Path

here = Path(__file__).parent
def img(name):
    return base64.b64encode((here / name / "4s.png").read_bytes()).decode()
def read(name, f):
    return (here / name / f).read_text().strip()
W, H, PAD, TOP = 844, 390, 30, 115
panels = []
for i, (name, title) in enumerate([("before", "Before: master"), ("after", "After: PR #152")]):
    x = PAD + i * (W + PAD)
    clicks = read(name, "clicks.txt")
    label = read(name, "label.txt")
    panels.append(f'''
<text x="{x}" y="40" font-size="26" font-weight="bold" fill="#fff">{title}</text>
<text x="{x}" y="70" font-size="18" fill="#ccc">4 s after tapping Play on a phone. Fullscreen button reads "{label}"</text>
<text x="{x}" y="96" font-size="18" fill="#ccc">Pad keys that reached the bar: {clicks} of 4</text>
<rect x="{x - 2}" y="{TOP - 2}" width="{W + 4}" height="{H + 4}" fill="{'#c0392b' if clicks != '0' else '#27ae60'}"/>
<image x="{x}" y="{TOP}" width="{W}" height="{H}" href="data:image/png;base64,{img(name)}"/>''')
total_w = PAD * 3 + W * 2
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{total_w}" height="{TOP + H + 90}" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#1b1d22"/>{''.join(panels)}
<text x="{PAD}" y="{TOP + H + 40}" font-size="18" fill="#ccc">Legend: /stream/play mid-game. The keys are ArrowLeft, Enter, Space, Enter, which is how Android sends a pad's D-pad and A; any that reaches the bar can press Stop.</text>
<text x="{PAD}" y="{TOP + H + 66}" font-size="18" fill="#ccc">Red frame: keys reached the bar. After: the bar has hidden itself, and a tap on the picture brings it back.</text>
</svg>'''
(here / "stream-bar.svg").write_text(svg)
