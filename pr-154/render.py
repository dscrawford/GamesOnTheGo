"""Renders the before/after update timings from the bench summaries to SVG."""
import re
import sys
from pathlib import Path

bench = Path(sys.argv[1])
out = Path(sys.argv[2])
LABELS = {
    "noop-update": "no-op gotg update",
    "noop-update-self": "no-op gotg update self",
    "gotg-commit-update": "update after a gotg-only commit",
}


def read(label):
    rows = {}
    for line in (bench / label / "summary.tsv").read_text().splitlines():
        name, secs, _ = line.split("\t")
        calls = bench / label / f"{name}.calls"
        n = sum(1 for c in calls.read_text().splitlines() if re.match(r"^[0-9.]+\t", c))
        built = len(set(re.findall(r"building '(/nix/store/[^']*gotg-game-[^']*)'",
                                   (bench / label / f"{name}.out").read_text())))
        rows[name] = (float(secs.split()[0]), n, built)
    return rows


before, after = read("before"), read("after")
games = len(list((bench / "after" / "state" / "games").glob("*.*.*")) ) - len(
    list((bench / "after" / "state" / "games").glob("*.by")))
W, row_h, left, top = 1040, 96, 280, 96
scale = (W - left - 330) / max(v[0] for v in before.values())
GRAY, BLUE, INK, MUTED = "#9aa0a6", "#2f6fde", "#1f2328", "#59636e"
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{top + row_h * 3 + 24}" '
       f'font-family="DejaVu Sans" font-size="14">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>',
       f'<text x="24" y="36" font-size="20" font-weight="bold" fill="{INK}">'
       f'Before / after: gotg update, {games} games, 5,000-row catalog</text>',
       f'<text x="24" y="62" fill="{MUTED}">Wall time (s); each bar names its nix calls and the game '
       f'wrappers it rebuilt. Before = master eca51ca, after = this branch.</text>',
       f'<rect x="{W - 250}" y="74" width="14" height="10" rx="2" fill="{GRAY}"/>'
       f'<text x="{W - 230}" y="84" fill="{INK}">before</text>'
       f'<rect x="{W - 160}" y="74" width="14" height="10" rx="2" fill="{BLUE}"/>'
       f'<text x="{W - 140}" y="84" fill="{INK}">after</text>']
for i, key in enumerate(LABELS):
    y = top + i * row_h + 10
    svg.append(f'<text x="24" y="{y + 30}" fill="{INK}" font-weight="bold">{LABELS[key]}</text>')
    for j, (rows, color) in enumerate(((before, GRAY), (after, BLUE))):
        secs, calls, built = rows[key]
        by = y + 6 + j * 34
        w = max(secs * scale, 3)
        svg.append(f'<rect x="{left}" y="{by}" width="{w:.1f}" height="26" rx="4" fill="{color}"/>')
        svg.append(f'<text x="{left + w + 8:.1f}" y="{by + 18}" fill="{INK}">{secs:.1f} s · '
                   f'{calls} nix calls · {built} games rebuilt</text>')
svg.append(f'<line x1="{left}" y1="{top}" x2="{left}" y2="{top + row_h * 3}" stroke="#d0d7de"/>')
svg.append("</svg>")
out.write_text("\n".join(svg))
print(before, after)
