"""PR 339 visual: which town each Animal Crossing mp launch plays, before and after."""
import sys

from PIL import Image, ImageDraw, ImageFont

out, mono, bold = sys.argv[1], sys.argv[2], sys.argv[3]
f = ImageFont.truetype(mono, 20)
b = ImageFont.truetype(bold, 24)
rows = [
    ("mp, mp-host", "mp town", "mp town", False),
    ("mp-Np player 1", "own town per variant", "mp town", True),
    ("mp-Np guests", "empty save/: 'no valid town'", "copy of mp town", True),
    ("Nookery", "own town", "own town", False),
]
W, H = 1240, 330
img = Image.new("RGB", (W, H), (24, 26, 30))
d = ImageDraw.Draw(img)
d.text((20, 16), "Which town each launch plays", font=b, fill=(230, 230, 230))
d.text((20, 64), "launch", font=b, fill=(200, 200, 200))
d.text((330, 64), "before (#326)", font=b, fill=(200, 200, 200))
d.text((800, 64), "after (#339)", font=b, fill=(200, 200, 200))
for i, (who, before, after, changed) in enumerate(rows):
    y = 110 + 44 * i
    d.text((20, y), who, font=f, fill=(170, 170, 170))
    d.text((330, y), before, font=f, fill=(230, 120, 110) if changed else (170, 170, 170))
    d.text((800, y), after, font=f, fill=(120, 220, 140) if changed else (170, 170, 170))
d.text((20, H - 40), "Legend: red = the old behaviour that broke Join as Guest; green = changed here.", font=f, fill=(140, 140, 140))
img.save(out)
