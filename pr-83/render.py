"""Before/after for PR #83: the game page on master vs the branch, both against tests/web/mock_server.py."""
import sys
from PIL import Image, ImageDraw, ImageFont
before, after, out, font = sys.argv[1:5]
a, b = Image.open(before).convert("RGB"), Image.open(after).convert("RGB")
H = 1120
a, b = a.crop((0, 0, 1100, min(H, a.height))), b.crop((0, 0, 1100, min(H, b.height)))
big, small = ImageFont.truetype(font, 34), ImageFont.truetype(font, 22)
W = a.width + b.width + 60
img = Image.new("RGB", (W, H + 150), "#0b0c0f"); d = ImageDraw.Draw(img)
d.text((20, 15), "Before (master): a game page has no way to stream it", font=big, fill="#e6e8eb")
d.text((a.width + 40, 15), "After (#83): Stream -> choose the machine", font=big, fill="#e6e8eb")
img.paste(a, (20, 70)); img.paste(b, (a.width + 40, 70))
d.text((20, H + 95), "Legend: mock server, user admin, n64/usa.game_00. One machine per state: desk ready (link to "
       "/stream/play/desk?game=...), the rest greyed with the reason; htpc offers its GOTG picker instead.",
       font=small, fill="#9aa3ad")
img.save(out)
