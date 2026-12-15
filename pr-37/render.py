"""Before/after of the controller drawings, anchors resolved through each console's yaml."""
import io
import re
import subprocess
import sys
import xml.etree.ElementTree as ET

import yaml
from PIL import Image, ImageDraw, ImageFont

REPO, BASE, OUT, FONT = sys.argv[1:5]
PAIRS = [("xboxseries", "xboxseries"), ("dualsense", "ps4"), ("generic", "generic"),
         ("generic", "playstation"), ("megadrive", "genesis")]
W, PANEL_H, TITLE = 620, 340, 54
BG, OLD, NEW = (24, 24, 32), (120, 200, 255), (255, 150, 40)
font = ImageFont.truetype(FONT, 15)
small = ImageFont.truetype(FONT, 12)


def show(rev, path):
    return subprocess.check_output(["git", "-C", REPO, "show", f"{rev}:{path}"])


def anchors(svg):
    root = ET.fromstring(svg)
    x0, y0, w, h = (float(v) for v in re.split(r"[\s,]+", root.get("viewBox").strip()))
    out = {}
    for el in root.iter():
        if el.tag.endswith("circle") and (el.get("id") or "").startswith("anchor-"):
            out[el.get("id")[7:]] = ((float(el.get("cx")) - x0) / w, (float(el.get("cy")) - y0) / h)
    return out, w / h


def panel(rev, art, console, before):
    cfg = yaml.safe_load(show(rev, f"config/controllers/{console}.yaml"))
    svg = show(rev, f"src/ui/assets/controllers/{art}.svg")
    found, aspect = anchors(svg)
    aliases = cfg.get("anchors") or {}
    width = min(W - 40, int((PANEL_H - 30) * aspect))
    height = int(width / aspect)
    png = subprocess.run(["rsvg-convert", "-w", str(width), "-h", str(height)], input=svg,
                         capture_output=True, check=True).stdout
    img = Image.new("RGB", (W, PANEL_H + TITLE), BG)
    ox, oy = (W - width) // 2, TITLE + (PANEL_H - height) // 2
    img.paste(Image.open(io.BytesIO(png)).convert("RGBA"), (ox, oy), Image.open(io.BytesIO(png)).convert("RGBA"))
    d = ImageDraw.Draw(img)
    drawn = 0
    for cid, label in cfg["controls"].items():
        uv = found.get(cid) or found.get(aliases.get(cid, ""))
        if not uv:
            continue
        drawn += 1
        x, y = ox + uv[0] * width, oy + uv[1] * height
        colour = OLD if before else NEW
        d.ellipse((x - 5, y - 5, x + 5, y + 5), fill=colour, outline=(0, 0, 0))
        if "stick_" not in cid:
            text = str(label).split(" (")[0]
            d.text((x + 7, y - 7), text, font=small, fill=(255, 255, 255), stroke_width=2, stroke_fill=(0, 0, 0))
    total = len(cfg["controls"])
    title = f"{'Before' if before else 'After'}: {art}.svg as {console}.yaml walks it"
    d.text((12, 8), title, font=font, fill=(255, 255, 255))
    d.text((12, 30), f"{drawn} of {total} controls on the drawing", font=small, fill=(200, 200, 210))
    return img


rows = [(panel(BASE, a, c, True), panel("HEAD", a, c, False)) for a, c in PAIRS]
sheet = Image.new("RGB", (W * 2 + 6, (PANEL_H + TITLE + 6) * len(rows) + 30), (60, 60, 70))
for i, (b, a) in enumerate(rows):
    sheet.paste(b, (0, i * (PANEL_H + TITLE + 6)))
    sheet.paste(a, (W + 6, i * (PANEL_H + TITLE + 6)))
ImageDraw.Draw(sheet).text(
    (12, sheet.height - 22),
    "Each dot is a control the walk visits, labelled with its yaml label (stick halves unlabelled). "
    "Blue = master, orange = this PR.", font=small, fill=(230, 230, 230))
sheet.save(OUT)
