"""PR #239: player 1's RetroArch profile in the pads golden, before and after; new lines in green."""

import sys
from xml.sax.saxutils import escape


def block(path):
    """The golden's first autoconfig file: its header and the lines before the button map."""
    lines = open(path).read().splitlines()
    start = next(i for i, l in enumerate(lines) if l.startswith("## state/") and l.endswith(".cfg"))
    body = []
    for l in lines[start + 1:]:
        if l.startswith("input_b_btn"):
            break
        body.append(l)
    return lines[start].rsplit("/", 1)[1], body


name, before = block(sys.argv[1])
_, after = block(sys.argv[2])
out = sys.argv[3]
lh, W = 24, 1100
panel = lambda: max(len(before), len(after)) * lh + 40
top = 130
H = top + panel() + 110
svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="16">',
    f'<rect width="{W}" height="{H}" fill="white"/>',
    '<text x="24" y="38" font-size="22" font-weight="bold">Before / After (#239): the profile gotg writes for player 1</text>',
    f'<text x="24" y="66" fill="#374151">autoconfig/sdl2/{escape(name)}, from tests/client/golden/pads (SM64 2p env). '
    f'Green = new ({len(after) - len(before)} lines).</text>',
    '<text x="24" y="88" fill="#374151">RetroArch scores vendor:product above the name, so the name-only profile lost to its stock X360 one.</text>',
]
for x, title, lines in ((24, "Before", before), (W // 2 + 6, "After", after)):
    svg.append(f'<text x="{x}" y="{top - 10}" font-weight="bold" font-size="18">{title}</text>')
    svg.append(f'<rect x="{x}" y="{top}" width="{W // 2 - 30}" height="{panel()}" fill="#f9fafb" stroke="#d1d5db"/>')
    for i, l in enumerate(lines):
        new = title == "After" and l not in before
        y = top + 30 + i * lh
        if new:
            svg.append(f'<rect x="{x + 4}" y="{y - 17}" width="{W // 2 - 38}" height="{lh}" fill="#dcfce7"/>')
        fill = "#15803d" if new else "#111"
        svg.append(f'<text x="{x + 12}" y="{y}" font-family="DejaVu Sans Mono" font-size="14" fill="{fill}">{escape(l)}</text>')
svg.append(
    f'<text x="24" y="{top + panel() + 36}" fill="#374151">The ids come from the pad\'s SDL GUID. '
    "Each launch also deletes the last launch's gotg-*.cfg first (stale seats).</text>"
)
svg.append(f'<text x="24" y="{top + panel() + 62}" fill="#374151">Button map below these lines is unchanged.</text>')
svg.append("</svg>")
open(out, "w").write("\n".join(svg))
