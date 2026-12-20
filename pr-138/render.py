"""Render before.txt / after.txt (real `gotg admin art warm` sessions) into one PNG."""
import html, subprocess
FS, LH, PAD, CW = 13, 18, 16, 7.85
panels = [("Before (master): misses never asked again, tally hides the backlog", "before.txt", "#b42318"),
          ("After (PR #138): compilation + drifted Japanese title get art, 40-day-old miss re-asked", "after.txt", "#067647")]
blocks, y, width = [], 50, 0
for title, path, colour in panels:
    lines = open(path).read().rstrip("\n").split("\n")
    width = max(width, max(len(l) for l in lines) * CW + 2 * PAD, len(title) * 8.6 + 2 * PAD)
    h = PAD * 2 + LH * len(lines) + 26
    blocks.append((title, lines, colour, y, h)); y += h + 14
W, H = int(max(width, 1080)) + 20, y + 26
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}"><rect width="100%" height="100%" fill="#fff"/>',
       f'<text x="10" y="30" font-family="DejaVu Sans" font-size="18" font-weight="bold">PR #138 — art warm: miss ageing, honest tally, title fallbacks</text>']
for title, lines, colour, top, h in blocks:
    out.append(f'<rect x="10" y="{top}" width="{W-20}" height="{h}" rx="6" fill="#0d1117" stroke="{colour}" stroke-width="3"/>')
    out.append(f'<text x="{10+PAD}" y="{top+22}" font-family="DejaVu Sans" font-size="14" font-weight="bold" fill="{"#ff8a80" if colour=="#b42318" else "#7ee2a8"}">{html.escape(title)}</text>')
    for i, l in enumerate(lines):
        fill = "#7ee2a8" if l.endswith(": art") else "#79c0ff" if l.startswith("$") else "#8b949e" if l.startswith("#") else "#e6edf3"
        out.append(f'<text x="{10+PAD}" y="{top+26+PAD+LH*i+4}" font-family="DejaVu Sans Mono" font-size="{FS}" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
out.append(f'<text x="10" y="{H-8}" font-family="DejaVu Sans" font-size="12" fill="#555">Legend: same five-game catalog and the repo\'s SteamGridDB (no match) + libretro stand-ins from tests/client; green = art found. Output captured from each branch, not typed.</text></svg>')
open("warm.svg", "w").write("\n".join(out))
subprocess.run(["rsvg-convert", "-o", "warm.png", "warm.svg"], check=True)
