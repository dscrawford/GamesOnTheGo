"""Before/after sheets for keep-what-you-play (PR on feat/web-keep-played) from real screenshots.

Usage: render2.py <pr-259 dir (previous behaviour)> <after-dir (web-e2e offline/)> <out-dir>
"""
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

before, after, out = map(Path, sys.argv[1:4])
out.mkdir(parents=True, exist_ok=True)
FONT = "/run/current-system/sw/share/X11/fonts/DejaVuSans.ttf"


def font(size):
    for f in (FONT, *Path("/nix/store").glob("*dejavu-fonts*/share/fonts/truetype/DejaVuSans.ttf")):
        try:
            return ImageFont.truetype(str(f), size)
        except OSError:
            continue
    return ImageFont.load_default()


def sheet(title, panels, height, name, legend):
    shots = []
    for path, caption in panels:
        im = Image.open(path).convert("RGB")
        im = im.resize((round(im.width * height / im.height), height))
        shots.append((im, caption))
    pad, head, cap = 24, 70, 64
    width = max(sum(i.width for i, _ in shots) + pad * (len(shots) + 1), 820)
    canvas = Image.new("RGB", (width, head + height + cap + 40), (250, 250, 250))
    d = ImageDraw.Draw(canvas)
    d.text((pad, 18), title, fill=(20, 20, 20), font=font(30))
    x = pad
    for im, caption in shots:
        canvas.paste(im, (x, head))
        d.rectangle((x - 1, head - 1, x + im.width, head + height), outline=(180, 180, 180))
        d.multiline_text((x, head + height + 8), caption, fill=(30, 30, 30), font=font(17))
        x += im.width + pad
    d.text((pad, head + height + cap + 8), legend, fill=(90, 90, 90), font=font(16))
    canvas.save(out / name)



# The previous behaviour: PR #259's own captures from the web-e2e check, first panel cut out.
prev = Image.open(before / "after-phone.png").convert("RGB")
w = prev.width
crop = prev.crop((0, 70, w // 4 + 10, prev.height - 40))
crop.save(out / "_prev.png")
sheet("Before: a download per game", [
    (out / "_prev.png", "↓ Download for offline on\neach game page"),
], 700, "before.png", "Legend: PR #259's capture from tests/web/e2e_offline.py (Pixel 7 profile).")

sheet("After: play it once and it stays on the device", [
    (after / "1-game-before-play.png", "Game page: no download button,\njust Play"),
    (after / "2-playing-online.png", "Played online once\n(kept as it loads)"),
    (after / "3-device-view-online.png", "This device: kept games\nand saves"),
    (after / "4-library-offline.png", "Network off: library of the\ngames played here"),
    (after / "6-playing-offline.png", "Boots offline, 0 requests\nto the service"),
], 520, "after-keep.png", "Legend: screenshots written by tests/web/e2e_offline.py in the web-e2e check (real service, real EmulatorJS).")

sheet("After: clearing games and saves", [
    (after / "17-device-before-clearing.png", "This device: 1 game, 1 save"),
    (after / "18-device-cleared.png", "Clear games, Clear saves:\nnothing left in OPFS"),
    (after / "12-phone-library-offline.png", "Phone, offline: ✓ On device"),
], 600, "after-clear.png", "Legend: same check; after clearing, the game no longer plays offline (asserted).")
(out / "_prev.png").unlink()
