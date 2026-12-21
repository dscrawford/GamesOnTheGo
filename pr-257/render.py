"""Before/after for the Stream-section PR, from real --apply output and checks.settings-stream's files."""
import sys
from PIL import Image, ImageDraw, ImageFont

font = lambda n: ImageFont.truetype(sys.argv[1], n)
W = 1500
before = open("before.txt").read().splitlines()
picks = open("picks.txt").read().splitlines()
sun = open("sunshine.txt").read().splitlines()
ml = [l for l in open("moonlight.txt").read().splitlines()]
# One line per stream: Moonlight's bitrate then its mode.
streams = [f"{ml[i].split('): ')[1]}  |  {ml[i + 1].split('): ')[1]}" for i in range(0, len(ml) - 1, 2)]
head = ["start: stream_play_moonlight at Balanced (1280x800), the preset's 60 fps"] + picks
rows = len(before) + 3 + max(len(head), len(streams), len(sun) // 2) + 1
h = 60 + 22 * len(before) + 90 + 22 * (len(head) + 2) + 70 + 22 * len(sun) + 60
img = Image.new("RGB", (W, h), "white")
d = ImageDraw.Draw(img)
y = 15
d.text((20, y), "Before (development 98a21491): Stream was its own panel; no setting row, no read-back", fill="black", font=font(22)); y += 40
for l in before:
    d.text((30, y), l, fill="#b00" if "not <row" in l else "#444", font=font(16)); y += 22
d.text((30, y), "(the panel's held A wrote apply.json and closed the menu; nothing said whether it took)", fill="#666", font=font(15)); y += 40
d.text((20, y), "After: stream.preset / stream.fps / stream.bitrate rows, in checks.settings-stream", fill="black", font=font(22)); y += 34
d.text((30, y), "gotg-killswitch --apply (the menu's worker)        what GOTG's Moonlight logged on each (re)connect", fill="#333", font=font(15)); y += 24
top = y
for l in head:
    d.text((30, y), l, fill="#060" if "now=" in l else "#444", font=font(16)); y += 22
y2 = top
for l in streams:
    d.text((760, y2), l, fill="#036", font=font(16)); y2 += 22
y = max(y, y2) + 20
d.text((30, y), "Sunshine's own log, each time Moonlight asked (launch/resume mode, encoder bitrate in bps):", fill="#333", font=font(15)); y += 24
for l in sun:
    d.text((30, y), l, fill="#036", font=font(16)); y += 22
img.save("before-after.png")
