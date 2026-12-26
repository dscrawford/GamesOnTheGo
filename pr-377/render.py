"""Before/after panel for PR 377 from the web-e2e's own screenshots (10a, 10b, 10d)."""
import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

here, font_dir = Path(sys.argv[1]), Path(sys.argv[2])
bold = ImageFont.truetype(str(font_dir / "DejaVuSans-Bold.ttf"), 26)
small = ImageFont.truetype(str(font_dir / "DejaVuSans.ttf"), 19)
panels = [
    ("10a-load-state-before.png", "Before: Load State opens a file picker",
     "GOTG's saved state (device + cloud) is not used at all"),
    ("10b-load-state-asks.png", "After: online, it asks and loads the cloud's state",
     "Pulled fresh: here the Deck's newer push. Cancel resumes the game."),
    ("10d-load-state-offline.png", "After: offline, this device's state",
     "Unsynced save on the device; the service is never asked"),
]
W, H, HEAD = 1100, 800, 90
out = Image.new("RGB", (W * len(panels), H + HEAD), "#ffffff")
d = ImageDraw.Draw(out)
for i, (name, title, legend) in enumerate(panels):
    out.paste(Image.open(here / name).convert("RGB").resize((W, H)), (i * W, HEAD))
    d.text((i * W + 20, 14), title, font=bold, fill="#111")
    d.text((i * W + 20, 52), legend, font=small, fill="#444")
out.save(here / "load-state.png")
