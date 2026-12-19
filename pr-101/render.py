"""Render before.txt / after.txt as stacked terminal panels to verdict.svg."""
import html
import sys

W, LH, PAD = 1000, 17, 14
panels = [
    ("Before: the failing step ends on Nix's last error, not the cause", "before.txt", "#c0392b"),
    ("After: v2.0.2 fetches, and the step ends with one verdict line", "after.txt", "#1e8449"),
]
out, y = [], 46
out.append(f'<text x="{PAD}" y="28" font-size="18" font-weight="bold" fill="#111">'
           'PR #101: Snowboard Kids 2 asset 404 + CI failure verdict (real logs, real script)</text>')
for title, path, colour in panels:
    lines = open(path).read().rstrip("\n").split("\n")
    h = 30 + LH * len(lines) + 12
    out.append(f'<rect x="{PAD}" y="{y}" width="{W - 2 * PAD}" height="{h}" rx="6" fill="#1b1d22" stroke="{colour}" stroke-width="3"/>')
    out.append(f'<text x="{PAD + 12}" y="{y + 21}" font-size="14" font-weight="bold" fill="{colour}" '
               f'style="filter:brightness(1.6)">{html.escape(title)}</text>')
    verdict = False
    for i, line in enumerate(lines):
        if line.startswith("$"):
            verdict = "nix-verdict" in line
        fill = "#8fd3ff" if line.startswith("$") else "#ffd866" if verdict else "#e6e6e6"
        out.append(f'<text x="{PAD + 12}" y="{y + 42 + i * LH}" font-size="12.5" fill="{fill}" '
                   f'xml:space="preserve">{html.escape(line)}</text>')
    y += h + 16
legend = "Legend: blue = command run, yellow = the verdict line this PR adds; logs from runs 50426875886 and 50431492219."
out.append(f'<text x="{PAD}" y="{y + 8}" font-size="12.5" fill="#333">{html.escape(legend)}</text>')
H = y + 22
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono">'
       f'<rect width="100%" height="100%" fill="#f4f4f4"/>{"".join(out)}</svg>')
open(sys.argv[1] if len(sys.argv) > 1 else "verdict.svg", "w").write(svg)
