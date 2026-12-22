"""Before/after panel for #272 from before.txt (CI attempt 1 on #271) and after.txt (forced wrong first PIN, this branch)."""
import sys
from PIL import Image, ImageDraw, ImageFont
mono, bold = sys.argv[1], sys.argv[2]
M, B, T = ImageFont.truetype(mono, 17), ImageFont.truetype(bold, 21), ImageFont.truetype(bold, 25)
before = open("before.txt").read().splitlines()
after = ["(first PIN deliberately wrong)"] + open("after.txt").read().splitlines()
W, lh = 900, 24
H = 70 + 40 + lh * len(before) + 30 + 40 + lh * len(after) + 20
img = Image.new("RGB", (W, H), "white"); d = ImageDraw.Draw(img)
d.text((16, 14), "settings-stream: a rejected Moonlight pairing", font=T, fill="black")
y = 64
for title, lines, col in (("Before (development, CI on #271): rejected, never retried", before, "#b30"),
                          ("After (#272): rejected attempt retried, check passes", after, "#0a5")):
    d.text((16, y), title, font=B, fill=col); y += 36
    for l in lines:
        c = "#b30" if ("Incorrect" in l or "FAIL" in l or "failed" in l) else ("#0a5" if "now=" in l else "#333")
        d.text((32, y), l, font=M, fill=c); y += lh
    y += 30
img.save("before-after.png")
