"""Before/after side by side, titled, with a one-line legend: compose.py <before> <after> <out> <legend>."""

import sys

from PIL import Image, ImageDraw, ImageFont

before, after, out, legend = sys.argv[1:5]
FONT = "/workspace/viz/DejaVuSans.ttf"
a, b = Image.open(before).convert("RGB"), Image.open(after).convert("RGB")
w = max(a.width, b.width)
a, b = (i.resize((w, int(i.height * w / i.width))) for i in (a, b))
pad, head, foot = 24, 56, 48
canvas = Image.new("RGB", (w * 2 + pad * 3, max(a.height, b.height) + head + foot + pad), (250, 250, 250))
d = ImageDraw.Draw(canvas)
big, small = ImageFont.truetype(FONT, 30), ImageFont.truetype(FONT, 22)
for x, img, title in ((pad, a, sys.argv[5] if len(sys.argv) > 5 else "Before: catalog order"), (pad * 2 + w, b, sys.argv[6] if len(sys.argv) > 6 else "After: recently played first")):
    d.text((x, 12), title, fill=(20, 20, 20), font=big)
    canvas.paste(img, (x, head))
d.text((pad, canvas.height - foot + 8), legend, fill=(70, 70, 70), font=small)
canvas.save(out)
