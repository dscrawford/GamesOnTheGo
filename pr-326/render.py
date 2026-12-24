"""PR visual: Animal Crossing variants before/after, plus the mp QA frame."""
import subprocess
import sys

from PIL import Image, ImageDraw, ImageFont

repo, frame, out = sys.argv[1], sys.argv[2], sys.argv[3]
font = ImageFont.truetype(sys.argv[4], 22)
bold = ImageFont.truetype(sys.argv[5], 26)


def variants(ref):
    names = subprocess.run(
        ["git", "-C", repo, "ls-tree", "--name-only", ref, "src/client/env/games/gamecube/"],
        capture_output=True, text=True, check=True,
    ).stdout.split()
    out = []
    for n in names:
        b = n.rsplit("/", 1)[1]
        if b.startswith("usa.animal_crossing") and b.endswith(".nix"):
            v = b.removeprefix("usa.animal_crossing").removesuffix(".nix").lstrip(".")
            out.append(f"$ gotg play usa.animal_crossing {v}".rstrip() + ("" if v else "   # Nookery"))
    return sorted(out, key=lambda s: (s.count(" ") > 3, len(s), s))


before, after = variants("origin/development"), variants("HEAD")
shot = Image.open(frame).convert("RGB").resize((640, 360))
W, H = 1320, 560
img = Image.new("RGB", (W, H), (24, 26, 30))
d = ImageDraw.Draw(img)
d.text((20, 16), f"Before: {len(before)} Animal Crossing launch", font=bold, fill=(230, 230, 230))
for i, line in enumerate(before):
    d.text((20, 60 + 30 * i), line, font=font, fill=(170, 170, 170))
d.text((20, 150), f"After: {len(after)} launches", font=bold, fill=(230, 230, 230))
for i, line in enumerate(after):
    new = line not in before
    d.text((20, 194 + 30 * i), line, font=font, fill=(120, 220, 140) if new else (170, 170, 170))
d.text((660, 16), "After: `mp` under Wine, sandbox gotg qa", font=bold, fill=(230, 230, 230))
img.paste(shot, (660, 60))
d.text((660, 430), "desktop mp-2p/4p: checks pass; HD: 19074 tex", font=font, fill=(170, 170, 170))
d.text((20, H - 40), "Legend: green = new variant on this PR; listed from the branch's real env files.", font=font, fill=(140, 140, 140))
img.save(out)
