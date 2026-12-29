"""Before/after panels from text files: render.py out.png title legend before.txt after.txt [font]."""
import sys
from PIL import Image, ImageDraw, ImageFont
out, title, legend, bfile, afile = sys.argv[1:6]
fontp = sys.argv[6]
f = lambda n: ImageFont.truetype(fontp, n)
def lines(p):
    head, *rest = open(p).read().rstrip("\n").split("\n")
    return head, rest
bh, b = lines(bfile); ah, a = lines(afile)
W = 1700; lh = 21
rows = max(len(b), len(a))
H = 70 + 40 + rows * lh + 60
img = Image.new("RGB", (W, H), "white"); d = ImageDraw.Draw(img)
d.text((20, 14), title, fill="black", font=f(24))
col = (W - 60) // 2
for x, h, ls, colr in [(20, bh, b, "#8a1c1c"), (40 + col, ah, a, "#1c6b2a")]:
    d.text((x, 58), h, fill=colr, font=f(19))
    y = 96
    for l in ls:
        mark = l.startswith("+ ")
        if mark:
            d.rectangle((x - 4, y - 1, x + col - 10, y + lh - 3), fill="#e3f5e6")
        d.text((x, y), l[2:] if mark else l, fill="#123" if mark else "#333", font=f(15))
        y += lh
d.line((30 + col, 56, 30 + col, H - 50), fill="#bbb")
d.text((20, H - 36), legend, fill="#555", font=f(14))
img.save(out)
