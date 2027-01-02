"""Before/after of GTA VI's build list, from rows.py's output on each tree, plus the recorded launch argv."""
import json
import sys
from html import escape

before, after = (json.load(open(p)) for p in sys.argv[1:3])
argv = [line.rstrip("\n") for line in open(sys.argv[3]) if line.strip()]
W, PAD = 1000, 40
parts, y = [], 0


def text(x, yy, s, size=30, weight="normal", fill="#1b1f24", mono=False):
    fam = "DejaVu Sans Mono" if mono else "DejaVu Sans"
    parts.append(
        f'<text x="{x}" y="{yy}" font-family="{fam}" font-size="{size}" font-weight="{weight}" fill="{fill}">{escape(s)}</text>'
    )


def panel(title, data, new=()):
    global y
    rows = data["rows"]
    h = 110 + 62 * len(rows) + 90
    parts.append(f'<rect x="20" y="{y + 20}" width="{W - 40}" height="{h}" rx="16" fill="#f6f8fa" stroke="#d0d7de" stroke-width="2"/>')
    text(PAD + 10, y + 75, title, 36, "bold")
    yy = y + 135
    for r in rows:
        fresh = r in new
        parts.append(
            f'<rect x="{PAD + 10}" y="{yy - 40}" width="{W - 2 * PAD - 20}" height="54" rx="10" '
            f'fill="{"#dafbe1" if fresh else "#ffffff"}" stroke="{"#1a7f37" if fresh else "#d0d7de"}" stroke-width="2"/>'
        )
        text(PAD + 30, yy, r + ("   ← new" if fresh else ""), 30, "bold" if fresh else "normal", "#1a7f37" if fresh else "#1b1f24")
        yy += 62
    d = data["default"]
    text(PAD + 10, yy + 20, f"Starts on: {d['nvidia']} (NVIDIA), {d['amd']} (AMD)", 28, fill="#57606a")
    y += h + 30


panel("Before: GTA VI's builds in the picker", before)
panel("After: GTA VI's builds in the picker", after, set(after["rows"]) - set(before["rows"]))
h = 110 + 44 * len(argv) + 40
parts.append(f'<rect x="20" y="{y + 20}" width="{W - 40}" height="{h}" rx="16" fill="#0d1117"/>')
text(PAD + 10, y + 75, "After: what Vodka Continued is started with", 34, "bold", "#f0f6fc")
yy = y + 130
for a in argv:
    a = a if len(a) <= 52 else "…" + a[-51:]
    text(PAD + 30, yy, a, 26, fill="#7ee787" if "series-x" in a else "#c9d1d9", mono=True)
    yy += 44
y += h + 40
print(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}"><rect width="100%" height="100%" fill="#fff"/>{"".join(parts)}</svg>')
