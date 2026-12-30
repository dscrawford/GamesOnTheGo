"""PR 502 visual: the library header before, and after with and without a granted Steam Controller."""

import sys

from PIL import Image, ImageDraw, ImageFont

FONT = sys.argv[1]
PANELS = [
    ("before.png", "Before: development", "Chrome has no gamepad for the Steam Controller; nothing on the page for it"),
    ("after-none.png", "After: nothing granted yet", "Chrome/Edge show 'Connect Steam Controller' (top right); one click opens the browser's chooser"),
    ("after-live.png", "After: a granted Puck (28de:1304) reporting",
     "Fake WebHID Puck in Chromium: it joins getGamepads, 'Controller' lights, D-pad right moved focus to tile 2"),
]
title_f = ImageFont.truetype(FONT + "/DejaVuSans-Bold.ttf", 22)
legend_f = ImageFont.truetype(FONT + "/DejaVuSans.ttf", 15)
crop = (0, 0, 1280, 430)
head = 64
out = Image.new("RGB", (1280, len(PANELS) * (crop[3] + head)), "white")
d = ImageDraw.Draw(out)
for i, (name, title, legend) in enumerate(PANELS):
    y = i * (crop[3] + head)
    d.text((16, y + 8), title, font=title_f, fill="black")
    d.text((16, y + 38), legend, font=legend_f, fill="#444")
    out.paste(Image.open(name).crop(crop), (0, y + head))
out.save("steam-controller.png")
