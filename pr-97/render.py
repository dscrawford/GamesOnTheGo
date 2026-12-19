"""Before/after terminal panels for PR 97, from the captured bats runs."""
import sys
from html import escape
from pathlib import Path

root = Path(sys.argv[1])
CW, LH, W = 7.8, 17, 1000
sections = [
    ("Sunshine's \"GOTG\" app runs", "cmd.txt", None),
    ("what is sent to sway: prep, the app, undo", "sway.txt", "focus"),
    ("a closed per-game stream (stream-game.log)", "close.txt", None),
]

def panel(side, title, x, y):
    out, yy = [], y + 30
    out.append(f'<text x="{x+12}" y="{yy}" font-size="18" font-weight="bold" fill="#fff">{escape(title)}</text>')
    yy += 14
    for head, name, bad in sections:
        f = root / f"out-{side}" / name
        lines = f.read_text().splitlines() if f.exists() else []
        if name == "cmd.txt" and (root / f"out-{side}" / "gamescope.txt").exists():
            lines += ["  which runs: gamescope " + (root / f"out-{side}" / "gamescope.txt").read_text().strip()]
        if name == "close.txt":
            lines = [l for l in lines if "claimed for" not in l and "in gamescope on" not in l]
        yy += 22
        out.append(f'<text x="{x+12}" y="{yy}" font-size="13" fill="#9ecbff">{escape(head)}</text>')
        for line in lines:
            while line:
                chunk, line = line[:118], line[118:]
                yy += LH
                hot = (bad and bad in chunk) or "still running" in chunk or chunk.startswith("took")
                colour = "#ff7b72" if hot and side == "before" else ("#7ee787" if hot or "exited" in chunk or "picker" in chunk or "assign" in chunk or "for_window" in chunk else "#d1d5da")
                out.append(f'<text x="{x+20}" y="{yy}" font-size="12.5" fill="{colour}" xml:space="preserve">{escape(chunk)}</text>')
                if line:
                    line = "    " + line
    return out, yy

parts, h = [], 0
y = 40
for side, title in [("before", "Before (master): the picker needs sway's focus; a closed game waits 8 s"),
                    ("after", "After (this branch): placed by pid, focus never moves; ends when the game is gone")]:
    p, yy = panel(side, title, 20, y)
    parts.append(f'<rect x="10" y="{y}" width="{W-20}" height="{yy-y+18}" rx="8" fill="#161b22" stroke="#30363d"/>')
    parts += p
    y = yy + 34
legend = "From tests/client/stream.bats on each branch (fake sway, stub gamescope). Red: what this PR removes; green: what replaces it."
parts.insert(0, f'<text x="14" y="26" font-size="14" fill="#c9d1d9">{escape(legend)}</text>')
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans Mono"><rect width="100%" height="100%" fill="#0d1117"/>{"".join(parts)}</svg>'
Path(sys.argv[2]).write_text(svg)
