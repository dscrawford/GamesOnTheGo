"""Render before/after terminal captures of three updates side by side."""
import sys
from PIL import Image, ImageDraw, ImageFont

def clean(path):
    out = []
    for line in open(path):
        line = line.rstrip("\n")
        if line.startswith("$ gotg update  [") or "could not read the catalog" in line:
            continue
        if line.startswith("$ ") or line.startswith("  "):
            out.append(line.replace("zelda-v1.refs ", "").replace("store: ", "store: "))
    return out

font_dir = sys.argv[3]
mono = ImageFont.truetype(f"{font_dir}/DejaVuSansMono.ttf", 15)
bold = ImageFont.truetype(f"{font_dir}/DejaVuSans-Bold.ttf", 19)
small = ImageFont.truetype(f"{font_dir}/DejaVuSans.ttf", 14)
panels = [("Before: three updates, nothing ever leaves the store", clean(sys.argv[1])),
          ("After: one build kept as the way back, the rest deleted", clean(sys.argv[2]))]
w, lh = 720, 21
h = 70 + lh * max(len(p[1]) for p in panels) + 50
img = Image.new("RGB", (w * 2 + 30, h), "#1e1f22")
d = ImageDraw.Draw(img)
for i, (title, lines) in enumerate(panels):
    x = 15 + i * (w + 0)
    d.text((x + 10, 15), title, font=bold, fill="#ffffff")
    y = 55
    for line in lines:
        col = "#9ecbff" if line.startswith("$") else "#d4d4d4"
        if "deleted" in line:
            col = "#7ee787"
        if "kept as" in line:
            col = "#e3b341"
        d.text((x + 10, y), line, font=mono, fill=col)
        y += lh
d.text((25, h - 32), "Same scripted library (tests/client/updates.bats shim): zelda moves v1→v4; mupen64-old is used only by v1. "
       "Store listing = paths left under the test's store.", font=small, fill="#8b949e")
img.save(sys.argv[4])
