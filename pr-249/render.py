"""Before/after of the picker's Steam entry, from the PR branch's built art.

Usage: render.py <repo> <art-dir> <out.svg>
"""

import base64
import html
import re
import struct
import sys
from pathlib import Path

repo, art, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])

# The grid names the client installs, read from the client itself.
steam = (repo / "src/client/lib/cmd-steam.sh").read_text()
block = re.search(r"STEAM_PICKER_ART=\((.*?)\)", steam, re.S).group(1)
pairs = [tuple(p.split()) for p in re.findall(r'"([^"]+)"', block)]
name_for = {src: "<appid>" + suffix for suffix, src in pairs}


def png_size(path):
    w, h = struct.unpack(">II", path.read_bytes()[16:24])
    return w, h


def uri(path):
    return "data:image/png;base64," + base64.b64encode(path.read_bytes()).decode()


BG, PANEL, TEXT, DIM = "#121214", "#1a1a1e", "#e8e8ec", "#96969e"
W = 1800
parts = []


def t(x, y, s, size=22, fill=TEXT, weight="normal", anchor="start"):
    parts.append(
        f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" '
        f'font-weight="{weight}" fill="{fill}" text-anchor="{anchor}">{html.escape(s)}</text>'
    )


def img(path, x, y, w, h):
    parts.append(f'<image href="{uri(path)}" x="{x}" y="{y}" width="{w}" height="{h}"/>')


def label(src, x, y):
    w, h = png_size(art / (src if src != "icon.ico" else "icon.png"))
    t(x, y, f"{name_for[src]}  ·  {w}x{h}", 18, DIM)


# Row 1: the library capsule, before and after.
t(40, 60, "Before: no artwork", 30, weight="bold")
t(40, 92, "Steam's blank tile, the name on it.", 18, DIM)
cw, ch = 240, 360
parts.append(f'<rect x="40" y="120" width="{cw}" height="{ch}" rx="6" fill="#2a2d33"/>')
t(40 + cw / 2, 120 + ch / 2, "Games On The Go", 22, DIM, anchor="middle")

ax = 420
t(ax, 60, "After: GOTG's own artwork", 30, weight="bold")
t(ax, 92, "Drawn from logo.svg + theme.yaml by Nix; installed by gotg steam picker.", 20, DIM)
img(art / "capsule.png", ax, 120, cw, ch)
label("capsule.png", ax, 505)
ww = 560
wh = 560 * 430 // 920
img(art / "wide.png", ax + cw + 40, 120, ww, wh)
label("wide.png", ax + cw + 40, 120 + wh + 25)
ix = ax + cw + 40
iy = 120 + wh + 60
for size in (128, 32, 16):
    img(art / "icon.png", ix, iy, size, size)
    ix += size + 24
label("icon.ico", ax + cw + 40, iy + 128 + 25)

# Row 2: the details page, as Steam composes it: hero, logo laid over it.
y2 = 700
t(40, y2, "After: the details page (hero, with the transparent logo over it)", 30, weight="bold")
hw = W - 80
hh = hw * 1240 // 3840
img(art / "hero.png", 40, y2 + 30, hw, hh)
lw = 520
lh = lw * png_size(art / "logo.png")[1] // 1280
img(art / "logo.png", 40 + hw / 2 - lw / 2, y2 + 30 + hh / 2 - lh / 2, lw, lh)
label("hero.png", 40, y2 + 30 + hh + 28)
label("logo.png", 400, y2 + 30 + hh + 28)
H = y2 + 30 + hh + 60

svg = (
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">'
    f'<rect width="{W}" height="{H}" fill="{BG}"/>'
    f'<line x1="370" y1="30" x2="370" y2="640" stroke="#33333a" stroke-width="2"/>'
    + "".join(parts)
    + "</svg>"
)
out.write_text(svg)
