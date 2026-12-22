"""Before/after for the melonDS settings PR, from development's --apply and checks.settings-melonds's files."""
import sys
from PIL import Image, ImageDraw, ImageFont

font = lambda n: ImageFont.truetype(sys.argv[1], n)
before = open("before.txt").read().splitlines()
picks = open("picks.txt").read().splitlines()
frames = open("frames.txt").read().splitlines()
names = ["start", "swapped", "unswapped", "swapped-again", "relaunched", "relaunched-unswapped"]
scale = 1 / 5
shots = {n: Image.open(f"{n}.png").convert("RGB") for n in names}
W = 1600
th = int(720 * scale)
h = 140 + 22 * len(before) + 70 + 22 * (len(picks) + len(frames)) + 60 + th + 60
img = Image.new("RGB", (W, h), "white")
d = ImageDraw.Draw(img)
y = 15
d.text((20, y), "melonDS's Swap screens and Speed rows in the overlay (settings slice d)", fill="black", font=font(26))
y += 48
d.text((20, y), "Before (development): env-nds's table has only gamescope's rows; --apply has no melonDS row", fill="black", font=font(20))
y += 36
for line in before:
    d.text((30, y), line, fill="#444", font=font(16)); y += 22
y += 20
d.text((20, y), "After: checks.settings-melonds, real melonDS 1.1 on our homebrew; each pick via gotg-killswitch --apply (XTEST hotkeys)", fill="black", font=font(20))
y += 36
for line in picks:
    d.text((30, y), line, fill="#0a5", font=font(16)); y += 22
y += 8
for line in frames:
    d.text((30, y), "seen: " + line, fill="#05a", font=font(16)); y += 22
y += 14
d.text((20, y), "The cage output after each swap pick, 1/5 size (top screen red, bottom blue; the dark part grows a pixel every 16 frames):", fill="black", font=font(16))
y += 26
x = 20
for n in names:
    t = shots[n].resize((int(shots[n].width * scale), int(shots[n].height * scale)))
    img.paste(t, (x, y))
    d.rectangle([x - 1, y - 1, x + t.width, y + t.height], outline="#888")
    d.text((x, y + t.height + 6), n, fill="black", font=font(13))
    x += t.width + 8
img = img.crop((0, 0, W, y + th + 40))
img.save("before-after.png")
