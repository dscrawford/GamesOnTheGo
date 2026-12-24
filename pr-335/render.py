"""Before/after title frames from gotg qa runs, with the dx run's verdict, as one PNG."""

import base64
import json
import subprocess
import sys

before_png, after_png, verdict_path, out = sys.argv[1:5]
verdict = json.load(open(verdict_path))
graded = "  ".join(f"{k} {'pass' if v.get('pass') else ('skip' if v.get('pass') is None else 'FAIL')}"
                   for k, v in verdict["checks"].items())


def img(path):
    return "data:image/png;base64," + base64.b64encode(open(path, "rb").read()).decode()


W, H, PAD, TOP = 876, 672, 24, 70
total_w = 2 * W + 3 * PAD
total_h = TOP + H + 90
svg = f"""<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink"
 width="{total_w}" height="{total_h}" font-family="DejaVu Sans">
<rect width="100%" height="100%" fill="#16181d"/>
<text x="{PAD}" y="45" fill="#eee" font-size="26">Before: gotg play usa.mario_party_4_rev1 (plain disc, Dolphin)</text>
<text x="{2 * PAD + W}" y="45" fill="#eee" font-size="26">After: gotg play usa.mario_party_4_rev1 dx (MP4DX 2.0.3)</text>
<image x="{PAD}" y="{TOP}" width="{W}" height="{H}" xlink:href="{img(before_png)}"/>
<image x="{2 * PAD + W}" y="{TOP}" width="{W}" height="{H}" xlink:href="{img(after_png)}"/>
<text x="{PAD}" y="{TOP + H + 38}" fill="#bbb" font-size="20">Title screens from headless gotg qa runs (llvmpipe/lavapipe, no pad). The dx disc is patched at first launch.</text>
<text x="{PAD}" y="{TOP + H + 70}" fill="#8fd18f" font-size="20">dx verdict (150 s run): {graded}</text>
</svg>"""
subprocess.run(["rsvg-convert", "-o", out], input=svg.encode(), check=True)
