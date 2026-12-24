"""PR 340 visual: the split-screen commands, with and without GOTG_ACMP_AUTOJOIN."""
import sys

from PIL import Image, ImageDraw, ImageFont

out, mono, bold = sys.argv[1], sys.argv[2], sys.argv[3]
f = ImageFont.truetype(mono, 20)
b = ImageFont.truetype(bold, 24)
W, H = 1240, 360
img = Image.new("RGB", (W, H), (24, 26, 30))
d = ImageDraw.Draw(img)
d.text((20, 16), "Commands in splitscreen/session.json", font=b, fill=(230, 230, 230))
d.text((20, 66), "default (as before):", font=b, fill=(200, 200, 200))
d.text((20, 104), "p1: gotg-acgc-mp …/acgc-mp --host <port>", font=f, fill=(170, 170, 170))
d.text((20, 134), "p2: gotg-acgc-mp …/coop/p2 --connect 127.0.0.1:<port>", font=f, fill=(170, 170, 170))
d.text((20, 184), "GOTG_ACMP_AUTOJOIN=1:", font=b, fill=(200, 200, 200))
d.text((20, 222), "p1: gotg-acgc-mp …/acgc-mp --host <port>", font=f, fill=(170, 170, 170))
d.text((530, 222), "--bootstrap-resident 0", font=f, fill=(120, 220, 140))
d.text((20, 252), "p2: gotg-acgc-mp …/coop/p2 --connect 127.0.0.1:<port>", font=f, fill=(170, 170, 170))
d.text((675, 252), "--guest", font=f, fill=(120, 220, 140))
d.text((20, H - 40), "Green = added only with the variable (asserted by acgcMpCoop).", font=f, fill=(140, 140, 140))
img.save(out)
