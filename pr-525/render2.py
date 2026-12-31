"""PR visuals after the rebase: the script row on vodka vs Darner, and the Darner script's run on the real service."""
import sys
from PIL import Image, ImageDraw, ImageFont
vodka, darner, transcript, out, bold, mono = sys.argv[1:7]
f = ImageFont.truetype
a, b = Image.open(vodka), Image.open(darner)
W = a.width + b.width + 60; H = max(a.height, b.height) + 110
img = Image.new("RGB", (W, H), (12, 12, 14)); d = ImageDraw.Draw(img)
d.text((20, 15), "Before (Mods: vodka): the script is the game alone", font=f(bold, 22), fill=(230, 230, 230))
d.text((a.width + 40, 15), "After (Mods: Darner): the script adds Darner's files", font=f(bold, 22), fill=(120, 200, 255))
img.paste(a, (20, 55)); img.paste(b, (a.width + 40, 55))
d.text((20, H - 40), "GTA VI in the mock catalog on the rebased PR branch; the Files links and Darner zip from #533 sit beside the script row.",
       font=f(mono, 15), fill=(160, 160, 160))
img.save(out + "/darner-script-row.png")
lines = open(transcript).read().splitlines()
fm = f(mono, 17); lh = 24
img = Image.new("RGB", (1180, 70 + lh * len(lines) + 50), (20, 20, 24)); d = ImageDraw.Draw(img)
d.text((20, 15), "After: the Darner script in a folder that already has the game, cut off in darner.exe, then run again",
       font=f(bold, 19), fill=(120, 200, 255))
for i, l in enumerate(lines):
    col = ((120, 220, 120) if l.endswith(": OK") or l.startswith("Done") else (255, 180, 90) if l.startswith(("^C", "27250688")) or l.endswith("33.3%")
           else (140, 190, 255) if l.startswith("$") else (225, 225, 225))
    d.text((20, 60 + i * lh), l, font=fm, fill=col)
d.text((20, img.height - 35), "Real service as API and byte host; runtime files via /games/<p>/<id>/<file>?runtime=darner. Green: sha256 matches runtime.json.",
       font=f(mono, 14), fill=(160, 160, 160))
img.save(out + "/darner-script-resume.png")
