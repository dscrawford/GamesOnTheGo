"""Before/after of PR #177, from shoot.py's two screenshots: render.py <repo> -> side-by-side.svg"""
import base64
import re
import sys
from pathlib import Path

repo = Path(sys.argv[1])
labels = re.findall(r'label: "([^"]+)"', (repo / "src/gotg/service/static/stream/touch.js").read_text())
controls = ["stick", "D-pad", *labels]
W, H, PAD, TOP = 844, 390, 24, 70


def img(name, x):
    data = base64.b64encode(Path(name).read_bytes()).decode()
    return f'<image x="{x}" y="{TOP}" width="{W}" height="{H}" href="data:image/png;base64,{data}"/>'


font = 'font-family="DejaVu Sans" fill="#eee"'
svg = f"""<svg xmlns="http://www.w3.org/2000/svg" width="{W * 2 + PAD * 3}" height="{TOP + H + 56}">
<rect width="100%" height="100%" fill="#16181c"/>
<text x="{PAD}" y="30" font-size="20" font-weight="bold" {font}>Before: master, a phone with no pad, mid-stream</text>
<text x="{PAD}" y="54" font-size="14" {font}>Nothing to press: the page sends only Gamepad API pads.</text>
<text x="{W + PAD * 2}" y="30" font-size="20" font-weight="bold" {font}>After: PR #177, the same phone</text>
<text x="{W + PAD * 2}" y="54" font-size="14" {font}>Thumbs on the stick (up-right) and A; lit blue = held.</text>
{img("before.png", PAD)}{img("after.png", W + PAD * 2)}
<rect x="{PAD}" y="{TOP}" width="{W}" height="{H}" fill="none" stroke="#555"/>
<rect x="{W + PAD * 2}" y="{TOP}" width="{W}" height="{H}" fill="none" stroke="#555"/>
<text x="{PAD}" y="{TOP + H + 34}" font-size="15" {font}>{len(controls)} on-screen controls, from stream/touch.js: {", ".join(controls)}. Shown on a touch screen with no pad; the bar's toggle overrides.</text>
</svg>"""
Path("side-by-side.svg").write_text(svg)
