"""Render before.txt / after.txt (real captures from capture.sh) as a titled before/after PNG for PR #38."""
import html, subprocess, sys
from pathlib import Path

here = Path(__file__).parent
MAX_LINES = 2  # per command: the rest of the usage text master prints is elided, with its count


def blocks(text):
    out, cur = [], None
    for line in text.splitlines():
        if line.startswith("$ "):
            cur = [line, []]
            out.append(cur)
        elif cur is not None and line:
            cur[1].append(line)
    return out


def lines_for(text):
    rows = []
    for cmd, body in blocks(text):
        rows.append(("cmd", cmd))
        for line in body[:MAX_LINES]:
            rows.append(("err" if "error" in line else "out", line))
        if len(body) > MAX_LINES:
            rows.append(("dim", f"  … {len(body) - MAX_LINES} more lines of gotg's usage"))
        rows.append(("gap", ""))
    return rows


CH, LH, PAD = 8.4, 19, 18
colors = {"cmd": "#7dd3fc", "out": "#e5e7eb", "err": "#fca5a5", "dim": "#9ca3af", "gap": "#000"}
panels = [
    ("Before (master): /stream/hosts and gotg stream do not exist", "#f87171", lines_for((here / "before.txt").read_text())),
    ("After (feat/stream-registry): a host registers, users list theirs + shared", "#4ade80", lines_for((here / "after.txt").read_text())),
]
width = int(max(len(t) for _, _, rows in panels for _, t in rows) * CH + 2 * PAD + 60)
y, parts = PAD, []
legend = "Legend: blue = command run, white = its real output, red = an error; both runs use the real client and service."
parts.append(f'<text x="{PAD}" y="{y + 14}" fill="#d1d5db" font-size="14">{html.escape(legend)}</text>')
y += 34
for title, accent, rows in panels:
    h = len(rows) * LH + 50
    parts.append(f'<rect x="{PAD/2}" y="{y}" width="{width - PAD}" height="{h}" rx="8" fill="#111827" stroke="{accent}" stroke-width="2"/>')
    parts.append(f'<text x="{PAD}" y="{y + 26}" fill="{accent}" font-size="17" font-weight="bold">{html.escape(title)}</text>')
    ty = y + 52
    for kind, text in rows:
        if text:
            parts.append(f'<text x="{PAD + 6}" y="{ty}" fill="{colors[kind]}" font-size="14" xml:space="preserve">{html.escape(text)}</text>')
        ty += LH
    y += h + 16
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{width}" height="{y}" font-family="DejaVu Sans Mono">'
       f'<rect width="100%" height="100%" fill="#030712"/>{"".join(parts)}</svg>')
(here / "registry.svg").write_text(svg)
subprocess.run(["rsvg-convert", "-o", str(here / "registry.png"), str(here / "registry.svg")], check=True)
print(width, y)
