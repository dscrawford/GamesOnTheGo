"""Before/after frames of gotg qa gamecube/usa.animal_crossing for PR #325."""
import re, sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

before_run, after_run, out = map(Path, sys.argv[1:4])
font = ImageFont.truetype(sys.argv[4], 30)
small = ImageFont.truetype(sys.argv[4], 22)

def loaded(run):
    m = re.search(r"Loaded (\d+) texture replacement\(s\)", (run / "session.log").read_text(errors="replace"))
    return int(m[1]) if m else 0

def frame(run, t):
    return Image.open(f"/workspace/viz/f/{run}-{t}.png").convert("RGB")

b, a = frame("before", 70), frame("after", 70)
# The same kind of thing in each frame: a cherry tree's foliage, 3x, nearest.
bz = b.crop((250, 400, 450, 600)).resize((600, 600), Image.NEAREST)
az = a.crop((0, 260, 200, 460)).resize((600, 600), Image.NEAREST)
W = b.width * 2 + 30
H = 70 + b.height + 30 + 600 + 70
img = Image.new("RGB", (W, H), (24, 24, 28))
d = ImageDraw.Draw(img)
nb, na = loaded(before_run), loaded(after_run)
d.text((10, 18), f"Before: no pack — Nookery loaded {nb} texture replacements", font=font, fill="white")
d.text((b.width + 40, 18), f"After: ACHD v25 — Nookery loaded {na} texture replacements", font=font, fill=(140, 230, 140))
img.paste(b, (0, 70)); img.paste(a, (b.width + 30, 70))
y = 70 + b.height + 30
img.paste(bz, ((b.width - 600) // 2, y)); img.paste(az, (b.width + 30 + (a.width - 600) // 2, y))
d.text((10, H - 55), "gotg qa gamecube/usa.animal_crossing at 70 s, llvmpipe in a sandbox. The title demo picks its scene at random, "
       "so the zoom shows a cherry tree in each (3×, nearest).", font=small, fill=(200, 200, 200))
img.save(out)
