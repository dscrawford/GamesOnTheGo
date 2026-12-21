"""PR 187: what each N64 environment runs, master vs the PR (runs.sh output)."""

import json
import sys
from xml.sax.saxutils import escape

before = json.load(open(sys.argv[1]))
after = json.load(open(sys.argv[2]))
out = sys.argv[3]


def runs(d):
    if d is None:
        return "—"
    return d["e"]


rows = []
for name in sorted(n for n in after if not n.endswith("-ares")):
    b, a = runs(before.get(name)), runs(after[name])
    twin = after.get(name + "-ares") if name != "env-n64" else after.get("env-n64-ares")
    alt = runs(twin) if twin else "—"
    rows.append((name.removeprefix("env-n64").lstrip("-") or "(env-n64: every plain game)", b, a, alt))

colour = {"ares": "#b45309", "retroarch": "#1d4ed8", "native port": "#6b7280", "—": "#9ca3af"}
W, rowh, top = 1080, 26, 126
H = top + rowh * len(rows) + 60
cols = [24, 560, 740, 920]
svg = [
    f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans" font-size="15">',
    f'<rect width="{W}" height="{H}" fill="white"/>',
    '<text x="24" y="36" font-size="22" font-weight="bold">Before (master) / After (#187): what each N64 environment runs</text>',
    '<text x="24" y="62" fill="#374151">Legend: blue = RetroArch (mupen64plus-next, Vulkan/ParaLLEl), orange = ares, grey = native port.'
    "</text>",
    '<text x="24" y="82" fill="#374151">Read from each environment\'s gotg-play derivation inputs, on master and on the PR branch (6955c58).</text>',
]
for x, h in zip(cols, ["environment", "before", "after", "`ares` variant"]):
    svg.append(f'<text x="{x}" y="{top - 14}" font-weight="bold">{h}</text>')
for i, (n, b, a, alt) in enumerate(rows):
    y = top + i * rowh
    if i % 2:
        svg.append(f'<rect x="12" y="{y}" width="{W - 24}" height="{rowh}" fill="#f3f4f6"/>')
    weight = ' font-weight="bold"' if b != a else ""
    svg.append(f'<text x="{cols[0]}" y="{y + 18}"{weight}>{escape(n)}</text>')
    for x, v in zip(cols[1:], (b, a, alt)):
        svg.append(f'<text x="{x}" y="{y + 18}" fill="{colour[v]}"{weight}>{v}</text>')
changed = sum(1 for r in rows if r[1] != r[2])
svg.append(
    f'<text x="24" y="{H - 22}" fill="#374151">{changed} of {len(rows)} environments change (bold); '
    "the Mario Party 3 combos stay on ares (Mp3-Combination FAQ).</text>"
)
svg.append("</svg>")
open(out, "w").write("\n".join(svg))
