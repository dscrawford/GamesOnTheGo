"""PR #89: the chooser on master vs the branch (same mock data), and the play page's cover."""
import sys
from PIL import Image, ImageDraw, ImageFont
before, after, play, out, font = sys.argv[1:6]
a, b, c = (Image.open(x).convert("RGB") for x in (before, after, play))
c = c.resize((int(c.width * 0.55), int(c.height * 0.55)))
big, small = ImageFont.truetype(font, 26), ImageFont.truetype(font, 18)
W = a.width + b.width + c.width + 80; H = max(a.height, b.height, c.height) + 120
img = Image.new("RGB", (W, H), "#0b0c0f"); d = ImageDraw.Draw(img)
x = 20
for im, title in ((a, "Before (master)"), (b, "After (#89)"), (c, "After: Play on cluster")):
    d.text((x, 15), title, font=big, fill="#e6e8eb"); img.paste(im, (x, 60)); x += im.width + 20
d.text((20, H - 45), "Legend: tests/web/mock_server.py; 'cluster' is the pod as the real registry has it "
       "(builds_on_play, n64/usa.game_00 not installed). Before: greyed. After: choosable, then the cover until 'playing'.",
       font=small, fill="#9aa0a6")
img.save(out)
