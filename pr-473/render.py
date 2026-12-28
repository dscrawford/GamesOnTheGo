"""PR #473: the QA pad before/after, from pad.py at both commits on #422's desktop timings."""
import re, sys
from PIL import Image, ImageDraw, ImageFont
F = sys.argv[1]
mono, bold, sans = (lambda s, n=n: ImageFont.truetype(f"{F}/{n}", s) for n in ("DejaVuSansMono.ttf", "DejaVuSans-Bold.ttf", "DejaVuSans.ttf"))
blocks = open("out.txt").read().split("$ ")[1:]
W, H = 1400, 560
im = Image.new("RGB", (W, H), "#0f1115"); d = ImageDraw.Draw(im)
d.text((24, 16), "PR #473: fix(qa): boot wait from the recording; per-game stick hold", font=bold(22), fill="#e8e8e8")
d.text((24, 48), "pad.py at each commit, run on a fake clock with #422's desktop timings: pad created, boot-wait file at 96.06 s, recording at 96.78 s, --boot-wait 150", font=sans(14), fill="#9aa3ad")
titles = ["Before (da7cadb4): pad.py", "After (782e04ab): default stick hold", "After (782e04ab): SFA qaStickHold = 0.08"]
for i, (b, t) in enumerate(zip(blocks, titles)):
    x = 24 + i * 456
    lines = b.strip().splitlines()
    frames = int(re.search(r"= (\d+) frames", b).group(1))
    rows = 1 + (frames - 1) // 6  # Foxhollow: an edge, then a repeat every 6 frames held
    start = float(re.search(r"at\s+([\d.]+) s", b).group(1))
    bad = start < 150 or rows > 1
    d.rounded_rectangle((x, 84, x + 440, 470), 8, fill="#181b21", outline="#d9534f" if i == 0 else "#2a2f38")
    d.text((x + 14, 94), t, font=bold(16), fill="#e8e8e8")
    y = 130
    d.text((x + 14, y), "$ " + lines[0], font=mono(14), fill="#9aa3ad"); y += 26
    for ln in lines[1:]:
        ln = " ".join(ln.split())
        d.text((x + 14, y), ln, font=mono(13), fill="#c9d1d9"); y += 22
    y += 20
    d.text((x + 14, y), "On SFA's GAME SELECT:", font=bold(14), fill="#e8e8e8"); y += 26
    for ln in (f"first Start {start:.1f} s into the recording", f"one 'down' moves {rows} row(s) (slot 1 -> {'Exit To Desktop' if rows >= 3 else 'slot ' + str(1 + rows)})"):
        d.text((x + 14, y), ln, font=mono(13), fill="#ff8a80" if bad and ("Exit" in ln or (start < 150 and "Start" in ln)) else "#5fd38d"); y += 22
d.text((24, 490), "Legend: red = the behaviour that ended #422's first launch at 64 s; green = after the fix. Row moves from Foxhollow's pad.c", font=sans(14), fill="#9aa3ad")
d.text((24, 512), "(an edge, then a repeat every 6 frames held); the desktop re-launch with both reached in-game play over 300 s.", font=sans(14), fill="#9aa3ad")
im.save("pr-473.png")
