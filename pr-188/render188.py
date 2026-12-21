"""PR 188: the core options each tuned game launches with, platform-only (before) vs its .opt (after)."""

import re
import sys
from pathlib import Path
from xml.sax.saxutils import escape

opts_dir, platform_default, platform_deck, out = sys.argv[1:5]


def read(p):
    return {
        m.group(1): m.group(2)
        for m in (re.fullmatch(r'(\S+) = "(.*)"', ln) for ln in Path(p).read_text().splitlines())
        if m
    }


platform = {"default": read(platform_default), "deck": read(platform_deck)}
rows = []
for f in sorted(Path(opts_dir).glob("*.opt")):
    game, machine = f.name[: -len(".opt")].rsplit(".", 1)
    after, before = read(f), platform[machine]
    for k in sorted(set(after) | set(before)):
        if after.get(k) != before.get(k):
            rows.append((game, "desktop" if machine == "default" else machine,
                         k.removeprefix("mupen64plus-"), before.get(k, "core default"), after.get(k, "core default")))

W, rowh, top = 1180, 26, 126
H = top + rowh * len(rows) + 50
cols = [24, 470, 570, 900, 1040]
svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="15">',
    f'<rect width="{W}" height="{H}" fill="white"/>',
    '<text x="24" y="36" font-size="22" font-weight="bold">Before / After (#188): core options a game launches with on RetroArch</text>',
    '<text x="24" y="62" fill="#374151">Before: the platform + machine options every game got. After: the game\'s .opt from'
    " n64-retroarch-games.toml.</text>",
    '<text x="24" y="82" fill="#374151">Only the keys that differ, read from the built .opt files; green = set by the table.'
    " Games not listed launch as before.</text>",
]
for x, h in zip(cols, ["game", "machine", "option", "before", "after"]):
    svg.append(f'<text x="{x}" y="{top - 12}" font-weight="bold">{h}</text>')
for i, r in enumerate(rows):
    y = top + i * rowh
    if i % 2:
        svg.append(f'<rect x="12" y="{y}" width="{W - 24}" height="{rowh}" fill="#f3f4f6"/>')
    for j, (x, v) in enumerate(zip(cols, r)):
        fill = ' fill="#15803d" font-weight="bold"' if j == 4 else (' fill="#6b7280"' if j == 3 else "")
        svg.append(f'<text x="{x}" y="{y + 18}"{fill}>{escape(v)}</text>')
svg.append(f'<text x="24" y="{H - 18}" fill="#374151">{len(rows)} option changes across '
           f'{len({r[0] for r in rows})} games.</text>')
svg.append("</svg>")
Path(out).write_text("\n".join(svg))
