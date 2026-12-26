"""Side-by-side: development vs this branch, a game running on a Pixel 7 when the server's revision changes."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

here = Path(__file__).parent
font = ImageFont.truetype(sys.argv[1], 34)
small = ImageFont.truetype(sys.argv[1], 24)
panels = [
    ("Before (development)", "Server moved to deploy-3. Nothing shows; the page stays on the old code.", "before-play.png"),
    ("After (this PR)", "Same moment: the game keeps running, and an Update chip waits for the player.", "after-play.png"),
]
crop = 900
w = 1082
img = Image.new("RGB", (w * 2 + 60, crop + 170), "#1e1e1e")
d = ImageDraw.Draw(img)
for i, (title, legend, name) in enumerate(panels):
    shot = Image.open(here / name).convert("RGB").crop((0, 0, w, crop))
    x = 20 + i * (w + 20)
    d.text((x, 20), title, font=font, fill="#ffffff")
    d.text((x, 70), legend, font=small, fill="#bbbbbb")
    img.paste(shot, (x, 150))
img.save(here / "before-after.png")
