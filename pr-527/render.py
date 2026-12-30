"""Before/after of the split-music checks, from the build logs in before.txt and after.txt."""
import sys
from PIL import Image, ImageDraw, ImageFont

font = ImageFont.truetype(sys.argv[1], 15)
bold = ImageFont.truetype(sys.argv[2], 18)
before = [l for l in open("before.txt").read().splitlines() if l]
after = [l for l in open("after.txt").read().splitlines() if l]
W, LH = 1500, 21
H = 110 + LH * max(len(before) + 4, len(after)) + 50
img = Image.new("RGB", (W, H), "#1e1f24")
d = ImageDraw.Draw(img)
d.text((20, 15), "Split-screen music: only player one's copy plays it (PR #527)", font=bold, fill="#ffffff")
d.text((20, 42), "nix build .#checks.x86_64-linux.{sm64Coop,wwhdCoop,ootCoop,acgcMpCoop}: one music check, run against both trees",
       font=font, fill="#a0a4ad")
cols = [(20, "Before: development's mods (guests' music untouched)", before + ["", "### acgcMpCoop", "(already muted its guests: unchanged)"]),
        (760, "After: this PR (each guest's own music setting = 0)", after)]
for x, title, lines in cols:
    d.text((x, 75), title, font=bold, fill="#ffd166")
    for i, line in enumerate(lines):
        c = "#ff6b6b" if ("Assertion" in line or line == "exit 1") else "#8ce99a" if "ok" in line else "#d0d4dc"
        text = line.replace("/build/state-2/coop/", "")
        text = text if len(text) < 80 else text[:77] + "..."
        d.text((x, 110 + i * LH), text, font=font, fill=c)
d.text((20, H - 32), f"Legend: red = the check fails (a guest has no music setting), green = passes. "
       f"{sum('ok' in l for l in after)} passing music checks after, {sum('Assertion' in l for l in before)} failing checks before.",
       font=font, fill="#a0a4ad")
img.save("music-checks.png")
