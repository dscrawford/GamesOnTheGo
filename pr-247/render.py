"""Before/after for #247: env-n64's table and --apply of the Shader row, from 785c16d3 and f0ade00f's real builds."""
import re, sys
from PIL import Image, ImageDraw, ImageFont

mono = ImageFont.truetype(sys.argv[1], 17)
bold = ImageFont.truetype(sys.argv[2], 24)
short = lambda l: re.sub(r"/nix/store/[a-z0-9]{32}-libretro-shaders-slang-[^/]+", "$SHADERS", l)
cols = [("Before: development at 785c16d3 (#228)", open("before.txt").read().splitlines()),
        ("After: #247 (f0ade00f)", [short(l) for l in open("after.txt").read().splitlines()])]
lh, w = 24, 1500
h = 150 + lh * max(len(c[1]) for c in cols) * 2 + 40
img = Image.new("RGB", (w, h), "white"); d = ImageDraw.Draw(img)
d.text((20, 15), "RetroArch's live Shader row (settings slice b)", fill="black", font=bold)
d.text((20, 50), "Real gotg-killswitch and env-n64 builds; a UDP listener stands in for RetroArch's command port 55355. "
       "$SHADERS = libretro-shaders-slang's shaders_slang.", fill="#555", font=ImageFont.truetype(sys.argv[1], 15))
y = 90
for title, lines in cols:
    d.text((20, y), title, fill="#0a5" if title.startswith("After") else "#b30", font=bold); y += 36
    for l in lines:
        colour = "#06c" if l.startswith("$") else ("#b30" if "not <row" in l or l == "exit 2" else ("#0a5" if "SET_SHADER" in l or "now=" in l else "black"))
        if l == "video.shader" and title.startswith("After"): colour = "#0a5"
        d.text((30, y), l, fill=colour, font=mono); y += lh
    y += 16
img.crop((0, 0, w, y + 10)).save("before-after.png")
