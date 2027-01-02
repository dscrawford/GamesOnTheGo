"""Render capture.txt (capture.sh's output) as two stacked terminal panels."""
import html
import re

text = re.sub(r"/tmp/tmp\.\w+/", "", open("capture.txt").read())
text = re.sub(r"\d{4}-\d\d-\d\dT[\d:]+: ", "", text)
panels = [p.strip("\n").splitlines() for p in text.split("## ")[1:]]
W, LH, FS = 1200, 30, 20
y, out = 0, []
verdict = {0: ("test fails: the message never reaches the terminal", "#dc2626"),
           1: ("test passes on Ubuntu and in the Nix sandbox", "#16a34a")}
for i, lines in enumerate(panels):
    title, body = lines[0], lines[1:]
    out.append(f'<text x="30" y="{y + 44}" font-size="28" font-weight="bold" font-family="DejaVu Sans">{html.escape(title)}</text>')
    h = LH * len(body) + 30
    out.append(f'<rect x="30" y="{y + 64}" width="{W - 60}" height="{h}" rx="8" fill="#111827"/>')
    for j, line in enumerate(body):
        color = "#fbbf24" if line.startswith("$") else "#e5e7eb"
        out.append(f'<text x="50" y="{y + 100 + j * LH}" font-size="{FS}" fill="{color}" font-family="DejaVu Sans Mono" xml:space="preserve">{html.escape(line)}</text>')
    msg, c = verdict[i]
    out.append(f'<text x="30" y="{y + 64 + h + 36}" font-size="24" fill="{c}" font-weight="bold" font-family="DejaVu Sans">{msg}</text>')
    y += 64 + h + 70
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}"><rect width="100%" height="100%" fill="white"/>' + "".join(out) + "</svg>"
open("launcher.svg", "w").write(svg)
