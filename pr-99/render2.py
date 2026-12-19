"""Before/after panels for PR 99, from the captured bats runs."""
import sys
from html import escape
from pathlib import Path

root = Path(sys.argv[1])
W = 1000
sections = [("the picker's client leaves (stream_watch)", "picker.txt"),
            ("a closed per-game stream, no game.pid (stream-game.log)", "close.txt")]

def panel(side, title, y):
    out, yy = [], y + 30
    out.append(f'<text x="32" y="{yy}" font-size="18" font-weight="bold" fill="#fff">{escape(title)}</text>')
    yy += 14
    for head, name in sections:
        yy += 22
        out.append(f'<text x="32" y="{yy}" font-size="13" fill="#9ecbff">{escape(head)}</text>')
        for line in (root / f"o-{side}" / name).read_text().splitlines():
            yy += 17
            bad = "still running after 8s" in line or (side == "b2" and "still running" in line)
            good = any(k in line for k in ("exited", "client left", "closed after", "only the launcher"))
            colour = "#ff7b72" if bad else "#7ee787" if good else "#d1d5da"
            out.append(f'<text x="40" y="{yy}" font-size="12.5" fill="{colour}" xml:space="preserve">{escape(line[:120])}</text>')
    return out, yy

parts, y = [], 40
for side, title in [("b2", "Before (master a01922c): the picker holds the host; the game waits 8 s"),
                    ("a2", "After (this branch): the idle picker ends; the game ends when it is gone")]:
    p, yy = panel(side, title, y)
    parts.append(f'<rect x="10" y="{y}" width="{W-20}" height="{yy-y+18}" rx="8" fill="#161b22" stroke="#30363d"/>')
    parts += p
    y = yy + 34
legend = "From tests/client/stream.bats on each branch. Red: what the owner saw on the desktop; green: what replaces it."
parts.insert(0, f'<text x="14" y="26" font-size="14" fill="#c9d1d9">{escape(legend)}</text>')
Path(sys.argv[2]).write_text(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#0d1117"/>{"".join(parts)}</svg>')
