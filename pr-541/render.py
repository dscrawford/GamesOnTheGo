import sys
from PIL import Image, ImageDraw, ImageFont
font = ImageFont.truetype(sys.argv[1], 15)
bold = ImageFont.truetype(sys.argv[2], 17)
panels = [("Before (development): Darner's preLaunch, TrueKeys on by default", open("before.txt").read().splitlines()),
          ("After (PR #541): controllers-only defaults, overridable; check passes", open("after.txt").read().splitlines())]
legend = "Legend: green = lines this PR adds. A DARNER_PC_CONTROLS or DARNER_MNK already in the environment wins."
W, lh = 1100, 21
H = 20 + sum(40 + lh * len(l) + 20 for _, l in panels) + 40
img = Image.new("RGB", (W, H), "#1e1e1e"); d = ImageDraw.Draw(img); y = 20
for title, lines in panels:
    d.text((20, y), title, font=bold, fill="#ffffff"); y += 34
    for ln in lines:
        new = "DARNER_PC_CONTROLS" in ln or "DARNER_MNK" in ln or "Controllers only" in ln or "every window" in ln
        d.text((30, y), ln, font=font, fill="#7ee787" if new else "#d0d0d0"); y += lh
    y += 26
d.text((20, y), legend, font=font, fill="#a0a0a0")
img.save("pr-541.png")
