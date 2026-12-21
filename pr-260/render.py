"""Before/after for the Dolphin settings PR, from development's --apply and checks.settings-dolphin's files."""
import sys
from PIL import Image, ImageDraw, ImageFont

font = lambda n: ImageFont.truetype(sys.argv[1], n)
before = open("before.txt").read().splitlines()
picks = open("picks.txt").read().splitlines()
frames = open("frames.txt").read().splitlines()
names = ["start", "res-2", "wide-2", "wide-3", "standard-3", "standard-1", "wide-1"]
scale = 1 / 8
shots = {n: Image.open(f"{n}.png").convert("RGB") for n in names}
W = 1500
th = max(int(s.height * scale) for s in shots.values())
h = 118 + 22 * len(before) + 60 + 22 * len(picks) + 50 + th + 60
img = Image.new("RGB", (W, h), "white")
d = ImageDraw.Draw(img)
y = 15
d.text((20, y), "Dolphin's Resolution and Aspect rows in the overlay (settings slice d)", fill="black", font=font(26))
y += 48
d.text((20, y), "Before (development): env-gamecube's table has only gamescope's rows; --apply has no Dolphin row", fill="black", font=font(20))
y += 36
for line in before:
    d.text((30, y), line, fill="#444", font=font(16)); y += 22
y += 20
d.text((20, y), "After: checks.settings-dolphin, real Dolphin 2609 on our homebrew; each pick via gotg-killswitch --apply, read back from Dolphin's screenshot", fill="black", font=font(20))
y += 36
for line in picks:
    d.text((30, y), line, fill="#0a5", font=font(16)); y += 22
y += 14
d.text((20, y), "Dolphin's screenshot after each pick, drawn at 1/8 of its size:", fill="black", font=font(16))
y += 26
x = 20
for n in names:
    s = shots[n]
    t = s.resize((int(s.width * scale), int(s.height * scale)))
    img.paste(t, (x, y))
    d.rectangle([x - 1, y - 1, x + t.width, y + t.height], outline="#888")
    d.text((x, y + t.height + 6), f"{n}  {s.width}x{s.height}", fill="black", font=font(13))
    x += max(t.width, 150) + 18
img = img.crop((0, 0, W, y + th + 40))
img.save("before-after.png")
