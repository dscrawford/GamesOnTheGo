"""Before/after: what each GOTG platform launches, from facts.nix over two checkouts."""

import json
import subprocess
import sys

before, after, out = sys.argv[1:4]
b, a = json.load(open(before)), json.load(open(after))
plats = ["nes", "snes", "gb", "gbc", "gba", "genesis", "psx", "n64"]
CORE = {
    "nestopia_libretro.so": "Nestopia",
    "snes9x_libretro.so": "Snes9x",
    "gambatte_libretro.so": "Gambatte",
    "mgba_libretro.so": "mGBA",
    "genesis_plus_gx_libretro.so": "Genesis Plus GX",
    "swanstation_libretro.so": "SwanStation",
    "mupen64plus_next_libretro.so": "Mupen64Plus-Next",
}


def label(f):
    if f["emulator"] == "ares":
        return "ares", "#b85c00"
    return f"RetroArch · {CORE.get(f['core'], f['core'])}", "#1f6feb"


W, ROW, TOP = 980, 44, 120
H = TOP + ROW * len(plats) + 70
cols = [30, 160, 440, 720, 850]
svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="16">',
    f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
    '<text x="30" y="40" font-size="24" font-weight="bold">Before (development) / After (this PR): what each platform runs</text>',
    '<text x="30" y="68" fill="#555">Read from each checkout\'s src/client/env/&lt;platform&gt;.nix and alternatives/; orange is ares.</text>',
]
for x, h in zip(cols, ["Platform", "Before", "After", "Run-ahead", "ares twin"]):
    svg.append(f'<text x="{x}" y="{TOP - 14}" font-weight="bold">{h}</text>')
changed = 0
for i, p in enumerate(plats):
    y = TOP + i * ROW
    if i % 2 == 0:
        svg.append(f'<rect x="20" y="{y}" width="{W - 40}" height="{ROW}" fill="#f3f5f8"/>')
    (bt, bc), (at, ac) = label(b[p]), label(a[p])
    changed += bt != at
    ty = y + 28
    svg.append(f'<text x="{cols[0]}" y="{ty}" font-weight="bold">{p}</text>')
    svg.append(f'<text x="{cols[1]}" y="{ty}" fill="{bc}">{bt}</text>')
    svg.append(f'<text x="{cols[2]}" y="{ty}" fill="{ac}" font-weight="bold">{at}</text>')
    ra = ("off → 1 frame" if a[p]["runahead"] and not b[p]["runahead"] else ("1 frame" if a[p]["runahead"] else "–"))
    svg.append(f'<text x="{cols[3]}" y="{ty}">{ra}</text>')
    tw = "kept" if b[p]["twin"] else ("new" if a[p]["twin"] else "–")
    svg.append(f'<text x="{cols[4]}" y="{ty}">{tw}</text>')
svg.append(
    f'<text x="30" y="{H - 25}" fill="#555">{changed} of {len(plats)} platforms move from ares to RetroArch; '
    f"{sum(a[p]['twin'] for p in plats)} keep ares one launch away (gotg play &lt;id&gt; ares).</text>"
)
svg.append("</svg>")
open(out + ".svg", "w").write("\n".join(svg))
subprocess.run(["rsvg-convert", out + ".svg", "-o", out], check=True)
