"""PR #235: what the MP3 combos run before/after (from gotg-play inputs), the core's ROM cap from the patch, and the 96 MiB boot."""

import base64
import re
import sys
from xml.sax.saxutils import escape


def read(p):
    return dict(line.strip().split("|", 1) for line in open(p) if "|" in line)


before, after, patch, shot, out = read(sys.argv[1]), read(sys.argv[2]), open(sys.argv[3]).read(), sys.argv[4], sys.argv[5]
old_cap, new_cap = (int(v, 16) for v in re.findall(r"^[-+]enum \{ CART_ROM_MAX_SIZE = (0x[0-9a-fA-F]+)", patch, re.M))
mib = lambda n: f"{n // 2**20} MiB"
rom = {"combo": "96 MiB (MP3+MP2+MP1)", "combo-mp2": "64 MiB (MP3+MP2)"}
colour = {"retroarch": "#2563eb", "ares": "#ea580c"}
rows = []
for cut in ("combo-mp2", "combo"):
    for suffix, how in (("", "default"), ("-ares", "`ares` variant")):
        attr = f"env-n64-usa_mario_party_3-{cut}{suffix}"
        rows.append((f"{cut} ({how})", rom[cut], before.get(attr, "—"), after.get(attr, "—")))

W, rowh, top = 1000, 34, 130
th = top + rowh * (len(rows) + 1) + 50
sw, sh = 640, 480
H = th + 70 + sh + 20
cols = [24, 330, 560, 760]
svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="16">',
    f'<rect width="{W}" height="{H}" fill="white"/>',
    '<text x="24" y="38" font-size="22" font-weight="bold">Before (master) / After (#235): what the Mario Party 3 combos run</text>',
    '<text x="24" y="66" fill="#374151">Blue = RetroArch (mupen64plus-next), orange = ares. Bold = changed.</text>',
    '<text x="24" y="88" fill="#374151">Read from each environment\'s gotg-play derivation inputs, before and after the merge.</text>',
]
for x, h in zip(cols, ["environment", "patched ROM", "before", "after"]):
    svg.append(f'<text x="{x}" y="{top}" font-weight="bold">{escape(h)}</text>')
for i, (name, size, b, a) in enumerate(rows):
    y = top + rowh * (i + 1)
    if i % 2 == 0:
        svg.append(f'<rect x="12" y="{y - 23}" width="{W - 24}" height="{rowh}" fill="#f3f4f6"/>')
    svg.append(f'<text x="{cols[0]}" y="{y}">{escape(name)}</text>')
    svg.append(f'<text x="{cols[1]}" y="{y}">{escape(size)}</text>')
    for x, v, old in ((cols[2], b, None), (cols[3], a, b)):
        weight = ' font-weight="bold"' if old is not None and v != old else ""
        svg.append(f'<text x="{x}" y="{y}" fill="{colour.get(v, "#111")}"{weight}>{escape(v)}</text>')
svg.append(
    f'<text x="24" y="{th - 12}" fill="#374151">mupen64plus ROM cap (CART_ROM_MAX_SIZE): before {mib(old_cap)}, '
    f'after {mib(new_cap)} (mupen64plus-big-roms.patch).</text>'
)
svg.append(f'<text x="24" y="{th + 30}" font-size="20" font-weight="bold">After: the 96 MiB combo boots to its menu on the patched core</text>')
svg.append(f'<text x="24" y="{th + 54}" fill="#374151">RetroArch + mupen64plus-next (angrylion, software) in the sandbox, ROM built from the library.</text>')
data = base64.b64encode(open(shot, "rb").read()).decode()
svg.append(f'<image x="24" y="{th + 70}" width="{sw}" height="{sh}" xlink:href="data:image/png;base64,{data}"/>')
svg.append("</svg>")
open(out, "w").write("\n".join(svg))
