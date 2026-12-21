"""Before/after for PR #252 from the real --apply output and the check's frames."""
import sys
from PIL import Image, ImageDraw, ImageFont

F = "/run/current-system/sw/share/X11/fonts/DejaVuSansMono.ttf"
font = lambda n: ImageFont.truetype(sys.argv[1], n)
W = 1500
before = open("before.txt").read().splitlines()
after = open("after.txt").read().splitlines()
counts = {l.split(":")[0]: l.split()[-1] for l in after if "x720" in l}
frames = ["nearest", "bilinear", "crt"]
tw, th = 480, 300
h = 60 + 22 * len(before) + 50 + 22 * len(after) + 60 + th + 70
img = Image.new("RGB", (W, h), "white")
d = ImageDraw.Draw(img)
y = 15
d.text((20, y), "Before (#247): the Shader row has no read-back; --apply can only say 'set'", fill="black", font=font(22)); y += 40
for l in before:
    d.text((30, y), l, fill="#b00" if "now=set" in l else "#444", font=font(16)); y += 22
y += 15
d.text((20, y), "After: read back from RetroArch's log ('[Shaders] Applying shader:'), in checks.settings-retroarch", fill="black", font=font(22)); y += 40
for l in after:
    d.text((30, y), l, fill="#060" if "now=" in l else "#444", font=font(16)); y += 22
y += 20
for i, f in enumerate(frames):
    x = 20 + i * (tw + 10)
    img.paste(Image.open(f + ".png").convert("RGB").resize((tw, th), Image.NEAREST), (x, y))
    d.text((x, y + th + 8), f"{f}: {counts[f]} colours", fill="black", font=font(15))
d.text((20, y + th + 30), "Frames: RetroArch's shaded screenshots (video_gpu_screenshot) of MrBoom, 1152x720, from the check's output.", fill="#444", font=font(15))
img.save("before-after.png")
