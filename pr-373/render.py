"""Rasterise the overlay scene dumped by viz_dump.rs into a titled before/after PNG."""
import json
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

OUT = Path(sys.argv[1])
FONT = sys.argv[2]


def rgba(c):
    return tuple(int(round(v * 255)) for v in c)


def mesh(img, tris):
    layer = Image.new("RGBA", img.size, (0, 0, 0, 0))
    d = ImageDraw.Draw(layer)
    for t in tris:
        d.polygon([(v[0], v[1]) for v in t], fill=rgba(t[0][2:]))
    img.alpha_composite(layer)


def scene(name):
    doc = json.loads((OUT / f"{name}.json").read_text())
    w, h = int(doc["width"]), int(doc["height"])
    img = Image.new("RGBA", (w, h), (40, 70, 60, 255))
    mesh(img, doc["under"])
    for s in doc["sprites"]:
        raw = Path(s["file"]).read_bytes()
        sp = Image.frombytes("RGBA", (s["w"], s["h"]), raw)
        if not s["picture"]:
            tint = Image.new("RGBA", sp.size, rgba(s["colour"]))
            tint.putalpha(sp.getchannel("A"))
            sp = tint
        img.alpha_composite(sp, (int(s["cx"] - s["w"] / 2), int(s["cy"] - s["h"] / 2)))
    mesh(img, doc["lines"])
    mesh(img, doc["over"])
    d = ImageDraw.Draw(img)
    for lab in doc["labels"]:
        f = ImageFont.truetype(FONT, max(8, int(lab["size"])))
        tw = d.textlength(lab["text"], font=f)
        x = {"Left": lab["x"], "Centre": lab["x"] - tw / 2, "Right": lab["x"] - tw}[lab["align"]]
        d.text((x, lab["y"]), lab["text"], font=f, fill=rgba(lab["colour"]), anchor="lm")
    return img


def titled(img, title, legend):
    f = ImageFont.truetype(FONT, 26)
    g = ImageFont.truetype(FONT, 18)
    out = Image.new("RGBA", (img.width, img.height + 90), (20, 20, 20, 255))
    d = ImageDraw.Draw(out)
    d.text((16, 12), title, font=f, fill=(255, 255, 255, 255))
    d.text((16, 52), legend, font=g, fill=(200, 200, 200, 255))
    out.alpha_composite(img, (0, 90))
    return out


before = titled(scene("before"), "Before: the menu's controller, cursor on B",
                "A rebinds B, but nothing says what B is bound to now, and only for your own pad.")
after = titled(scene("after"), "After: Start on seat 2 opens Configure",
               "Seat 2's DualSense: every GameCube control beside its inputs; B chosen, ringed on the drawing.")
both = Image.new("RGBA", (before.width, before.height + after.height + 12), (0, 0, 0, 255))
both.alpha_composite(before, (0, 0))
both.alpha_composite(after, (0, before.height + 12))
both.convert("RGB").save(OUT / "configure.png")
