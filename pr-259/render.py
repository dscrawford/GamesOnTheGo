"""Before/after sheets for the offline-play PR from real screenshots.

Usage: render.py <before-dir> <after-dir (web-e2e's offline/)> <out-dir>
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
    width = sum(i.width for i, _ in shots) + pad * (len(shots) + 1)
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


sheet("Before (development): a phone with the network off", [
    (before / "before-game.png", "Game page: Play needs the\nnetwork; no way to keep it"),
    (before / "before-offline.png", "Network off, app reopened:\nblank (ERR_INTERNET_DISCONNECTED)"),
], 900, "before-phone.png", "Legend: Pixel 7 profile, the real service from origin/development.")

sheet("After: download, then airplane mode (Pixel 7, real service + EmulatorJS)", [
    (after / "11-phone-downloaded.png", "↓ Download for offline:\n✓ Downloaded, size shown"),
    (after / "12-phone-library-offline.png", "Offline: library of downloads,\ncover from the device"),
    (after / "13-phone-playing-offline.png", "Boots offline, 0 requests to the\nservice (EmulatorJS menu shows at start)"),
    (after / "14-phone-pad-in-hand.png", "Bluetooth pad in hand:\non-screen buttons hide"),
], 900, "after-phone.png", "Legend: screenshots written by tests/web/e2e_offline.py in the web-e2e check.")

sheet("After: saves and accounts (desktop window)", [
    (after / "5-game-offline.png", "Offline game page: Stream and\nInstall greyed out"),
    (after / "7-unsynced-save.png", "Offline tab: saved on this device,\nnot synced yet"),
    (after / "9-conflict.png", "Back online, server moved on:\nasked, nothing overwritten"),
    (after / "15-other-account-offline.png", "Another account offline:\nnot its download"),
], 560, "after-saves.png", "Legend: same check; the conflict is a save pushed by another device while this one was offline.")
