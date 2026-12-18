"""Before/after: libretro boxes the matcher cannot find, per platform, from selfmatch.py's JSON."""
import json, sys
from pathlib import Path
before = json.loads(Path(sys.argv[1]).read_text()); after = json.loads(Path(sys.argv[2]).read_text())
out = Path(sys.argv[3])
order = sorted(before, key=lambda p: -before[p]["lost"])
top = max(v["lost"] for v in before.values())
scale = 10 ** (len(str(top)) - 1); top = -(-top // scale) * scale
INK, INK2, GRID, BAR = "#1F2328", "#59636E", "#E6E8EB", "#2F6FDE"
W, H, L, R, T, ROW = 720, 320, 70, 90, 78, 36

def panel(title, data, name):
    plot = W - L - R
    s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">',
         f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>',
         f'<text x="20" y="30" font-size="18" font-weight="bold" fill="{INK}">{title}</text>',
         f'<text x="20" y="52" font-size="12" fill="{INK2}">Retail libretro box-art names that libretro.find() cannot match from the importer\'s own title/id. Lower is better.</text>']
    for t in range(0, top + 1, top // 4):
        x = L + plot * t / top
        s.append(f'<line x1="{x:.1f}" y1="{T-6}" x2="{x:.1f}" y2="{T+ROW*len(order)}" stroke="{GRID}"/>')
        s.append(f'<text x="{x:.1f}" y="{T+ROW*len(order)+16}" font-size="11" fill="{INK2}" text-anchor="middle">{t}</text>')
    for i, p in enumerate(order):
        y = T + i * ROW; v = data[p]["lost"]; w = max(plot * v / top, 0)
        s.append(f'<text x="{L-10}" y="{y+ROW/2+4}" font-size="13" fill="{INK}" text-anchor="end">{p}</text>')
        if w:
            s.append(f'<rect x="{L}" y="{y+8}" width="{w:.1f}" height="{ROW-16}" rx="4" fill="{BAR}"/>')
        s.append(f'<text x="{L+w+6:.1f}" y="{y+ROW/2+4}" font-size="12" fill="{INK}">{v} of {data[p]["retail"]}</text>')
    total = sum(v["lost"] for v in data.values())
    s.append(f'<text x="20" y="{H-14}" font-size="12" fill="{INK2}">Total unmatchable: {total}. Names from libretro-thumbnails on GitHub, 2026-12-18.</text>')
    s.append("</svg>")
    (out / f"{name}.svg").write_text("\n".join(s))

panel("Before (master): libretro boxes lost to name matching", before, "match-before")
panel("After (this PR): libretro boxes lost to name matching", after, "match-after")
