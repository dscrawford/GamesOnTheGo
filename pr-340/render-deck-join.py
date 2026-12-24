"""PR 340 visual: player one's client_log on the Deck before and after per-guest profiles."""
import sys
import textwrap

from PIL import Image, ImageDraw, ImageFont

out, mono, bold, before, after = sys.argv[1:6]
f = ImageFont.truetype(mono, 15)
b = ImageFont.truetype(bold, 20)
panels = []
for title, path in ((f"Before (226e5bfe, Deck run 3): every guest is \"Guest\"", before), ("After (89b6654e, Deck run 4): guest_p2.ini / guest_p3.ini", after)):
    lines = [w for l in open(path).read().splitlines() for w in textwrap.wrap(l, 118, subsequent_indent="    ")]
    panels.append((title, lines))
W = 1240
H = 60 + sum(40 + 22 * len(l) + 20 for _, l in panels) + 40
img = Image.new("RGB", (W, H), (24, 26, 30))
d = ImageDraw.Draw(img)
d.text((20, 14), "mp-3p, GOTG_ACMP_AUTOJOIN=1: host lines of player one's client_log.txt", font=b, fill=(230, 230, 230))
y = 60
ready = 0
for title, lines in panels:
    d.text((20, y), title, font=b, fill=(200, 200, 200))
    y += 36
    for l in lines:
        c = (120, 220, 140) if "-> READY" in l else (240, 110, 110) if "REFUSED" in l or "disconnected" in l else (170, 170, 170)
        d.text((30, y), l, font=f, fill=c)
        y += 22
    y += 20
n = [sum("-> READY" in l for l in open(p)) for p in (before, after)]
d.text((20, H - 34), f"Green = a guest reached READY ({n[0]} before, {n[1]} after); red = refused. Lines copied from the relay's Deck logs.", font=f, fill=(140, 140, 140))
img.save(out)
