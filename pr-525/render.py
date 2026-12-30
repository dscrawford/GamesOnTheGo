"""PR visuals: the game page before/after (from e2e_render screenshots) and the script's resume run (QA transcript)."""
import sys
from PIL import Image, ImageDraw, ImageFont
before, after, transcript, out = sys.argv[1:5]
F = "/usr/share/fonts"  # replaced below
def font(path, size): return ImageFont.truetype(path, size)
bold, mono = sys.argv[5], sys.argv[6]
crop = (310, 50, 1080, 330)
a, b = Image.open(before).crop(crop), Image.open(after).crop(crop)
W = a.width + b.width + 60; H = a.height + 110
img = Image.new("RGB", (W, H), (12, 12, 14)); d = ImageDraw.Draw(img)
d.text((20, 15), "Before: one zip of 130 files, no resume", font=font(bold, 22), fill=(230, 230, 230))
d.text((a.width + 40, 15), "After: + a script per shell, saved then run", font=font(bold, 22), fill=(120, 200, 255))
img.paste(a, (20, 55)); img.paste(b, (a.width + 40, 55))
d.text((20, H - 40), "GTA VI in the mock catalog (194.6 GiB, 130 files), rendered by tests/web/e2e_render.py on development and on the PR branch.",
       font=font(mono, 15), fill=(160, 160, 160))
img.save(out + "/page-before-after.png")
lines = open(transcript).read().splitlines()
fm = font(mono, 18); lh = 26
img = Image.new("RGB", (1100, 70 + lh * len(lines) + 50), (20, 20, 24)); d = ImageDraw.Draw(img)
d.text((20, 15), "After: the saved script, cut off mid-file, then run again (real service, 3 files, 188 MiB)", font=font(bold, 20), fill=(120, 200, 255))
for i, l in enumerate(lines):
    col = (120, 220, 120) if l.endswith(": OK") or l.startswith("Done") else (255, 180, 90) if l.startswith(("^C", "31428608")) else (140, 190, 255) if l.startswith("$") else (225, 225, 225)
    d.text((20, 60 + i * lh), l, font=fm, fill=col)
d.text((20, img.height - 35), "Orange: the cut-off and the .part it left. Green: finished, and every sha256 matches the catalog.", font=font(mono, 15), fill=(160, 160, 160))
img.save(out + "/script-resume.png")
