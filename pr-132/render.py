"""Render the stream_watch replay (master vs branch) as a before/after table PNG source (SVG)."""
import json, sys
from xml.sax.saxutils import escape

def rows(path):
    out = []
    for ln in open(path):
        t, line, js = ln.rstrip("\n").split("|", 2)
        out.append((t, line, json.loads(js)))
    return out

before, after = rows(sys.argv[1]), rows(sys.argv[2])
W, RH, TOP = 1100, 30, 120
H = TOP + RH * len(before) + 70
s = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="15">',
     f'<rect width="{W}" height="{H}" fill="#ffffff"/>',
     '<text x="20" y="34" font-size="21" font-family="DejaVu Sans" font-weight="bold">stream_watch fed the desktop\'s Sunshine log, 2026-12-19 15:54-15:58</text>',
     '<text x="20" y="60" font-size="14" font-family="DejaVu Sans" fill="#555">stream-clients.json after each line, from the real stream_watch on each branch (at most one client connected at any time)</text>',
     '<text x="610" y="100" font-family="DejaVu Sans" font-weight="bold">Before: master</text>',
     '<text x="850" y="100" font-family="DejaVu Sans" font-weight="bold">After: this PR</text>']
for i, ((t, line, b), (_, _, a)) in enumerate(zip(before, after)):
    y = TOP + i * RH
    if i % 2:
        s.append(f'<rect x="10" y="{y - 20}" width="{W - 20}" height="{RH}" fill="#f3f4f6"/>')
    s.append(f'<text x="20" y="{y}" fill="#555">{t}</text><text x="120" y="{y}">{escape(line)}</text>')
    for x, d, ok in ((610, b, b == a), (850, a, True)):
        col = "#111" if ok else "#c0392b"
        armed = "  deadline set" if d["armed"] else ""
        s.append(f'<text x="{x}" y="{y}" fill="{col}" font-weight="{"normal" if ok else "bold"}">clients {d["clients"]}{armed}</text>')
y = TOP + RH * len(before) + 25
s.append(f'<text x="20" y="{y}" font-family="DejaVu Sans" font-size="14" fill="#555">Red: a count no client matches (no app means nobody watching).</text>')
s.append(f'<text x="20" y="{y + 22}" font-family="DejaVu Sans" font-size="14" fill="#555">Master never sets the --end-after deadline; the branch sets it at the last DISCONNECTED.</text>')
s.append("</svg>")
print("\n".join(s))
