"""Before/after terminal captures for PR 143, from capture.bats run on master and the PR branch."""
import sys
from html import escape
from pathlib import Path

here = Path(sys.argv[1])
panels = [
    ("Before: master ef69f65", here / "master.txt", "#c0392b"),
    ("After: PR #143", here / "GamesOnTheGo.txt", "#27ae60"),
]
CH, LH, PAD = 7.8, 18, 16
lines = {t: p.read_text().rstrip("\n").splitlines() for t, p, _ in panels}
w = int(max(len(l) for ls in lines.values() for l in ls) * CH + 2 * PAD)
h = int(max(len(ls) for ls in lines.values()) * LH + 2 * PAD + 34)
W, H = 2 * w + 3 * PAD, h + 110
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
       f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
       f'<text x="{PAD}" y="30" font-family="DejaVu Sans" font-size="18" font-weight="bold">'
       'Host "desk" registered as 127.0.0.2 (dead, like the LAN off-site), 127.0.0.1 (alive, like the tailnet)</text>']
for i, (title, _, colour) in enumerate(panels):
    x0, y0 = PAD + i * (w + PAD), 50
    out.append(f'<rect x="{x0}" y="{y0}" width="{w}" height="{h}" rx="6" fill="#1e1e1e" stroke="{colour}" stroke-width="3"/>')
    out.append(f'<text x="{x0 + PAD}" y="{y0 + 24}" fill="{colour}" font-family="DejaVu Sans" font-size="15" font-weight="bold">{escape(title)}</text>')
    for j, line in enumerate(lines[title]):
        fill = "#e0e0e0"
        if line.startswith("$ "):
            fill = "#8ab4f8"
        elif "did not answer" in line or "could not" in line or line == "[exit 11]":
            fill = "#ff8a80"
        elif "streaming from" in line or line.startswith("played") or line == "[exit 0]":
            fill = "#a5d6a7"
        out.append(f'<text x="{x0 + PAD}" y="{y0 + 50 + j * LH}" fill="{fill}" xml:space="preserve">{escape(line)}</text>')
out.append(f'<text x="{PAD}" y="{H - 40}" font-family="DejaVu Sans" font-size="13" fill="#333">'
           "Legend: real gotg client and service from each tree; Moonlight is the test suite's stand-in, which fails on 127.0.0.2 as an unreachable host does.</text>")
out.append(f'<text x="{PAD}" y="{H - 20}" font-family="DejaVu Sans" font-size="13" fill="#333">'
           "Already paired under 127.0.0.2: after the change, streaming via 127.0.0.1 asks for no new pairing. Port shown as 47989 (the test listener's port replaced).</text>")
out.append("</svg>")
(here / "addresses.svg").write_text("\n".join(out))
