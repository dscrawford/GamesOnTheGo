"""Before/after for PR #265 from real `gotg qa` output and the frames it graded."""
import sys
from PIL import Image, ImageDraw, ImageFont

font = lambda n: ImageFont.truetype(sys.argv[1], n)
lines = lambda f: open(f).read().splitlines()
W = 1600
before = ["$ gotg qa usa.super_mario_64 --settings"] + lines("before-run.txt")
help_ = lines("after-help.txt")
after_help = [help_[0]] + help_[21:27]
n64, gc = lines("after-n64.txt"), lines("after-gc.txt")
tw, th = 384, 216
L = 22
h = 30 + 40 + L * len(before) + 30 + 40 + L * (len(after_help) + len(n64) + len(gc) + 4) + 30 + 2 * (th + 40) + 40
img = Image.new("RGB", (W, h), "white")
d = ImageDraw.Draw(img)
y = 20


def block(title, rows, colour):
    global y
    d.text((20, y), title, fill="black", font=font(22))
    y += 40
    for r in rows:
        d.text((30, y), r, fill=colour(r), font=font(16))
        y += L


grade = lambda r: "#333" if not r.startswith("  video.") else "#b00" if " fail " in r else "#060" if " pass " in r else "#666" if " skip " in r else "#333"
block("Before (development): qa has no settings walk", before, lambda r: "#b00" if "error" in r else "#333")
y += 30
block("After: --settings, and its table from real runs in a Scooter sandbox (no GPU, uinput or gamescope)",
      after_help + ["", "Super Mario 64, RetroArch (env-n64):"] + n64 + ["", "Cubivore, Dolphin (env-gamecube):"] + gc,
      grade)
y += 20


def strip(label, files):
    global y
    for i, (f, cap) in enumerate(files):
        x = 20 + i * (tw + 10)
        img.paste(Image.open(f).convert("RGB").resize((tw, th), Image.LANCZOS), (x, y))
        d.text((x, y + th + 6), cap, fill="black", font=font(15))
    d.text((20 + len(files) * (tw + 10), y + 4), label, fill="#444", font=font(15))
    y += th + 40


strip("", [(f"n64-{v}.png", f"SM64 video.shader={v}") for v in ("nearest", "bilinear", "crt", "lcd")])
strip("", [("gc-4-3.png", "Cubivore video.aspect=4:3"), ("gc-16-9.png", "Cubivore video.aspect=16:9")])
d.text((20, y - 10), "Frames: the ones the walk took from each run's recording (settings/frames/), one second after each apply.",
       fill="#444", font=font(15))
img.save("before-after.png")
