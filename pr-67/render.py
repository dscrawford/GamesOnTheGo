"""PR visuals: real terminal captures (before = master, after = this branch) and the picker's new screen."""
import base64, html, sys
from pathlib import Path

viz = Path(sys.argv[1])
FONT = "DejaVu Sans Mono"
BG, FG, DIM, ACC = "#111214", "#e6e6e6", "#9a9a9a", "#4f8fd6"

def term(lines, x, y, w, title, legend, colour):
    line_h = 19
    h = 70 + line_h * len(lines) + 34
    out = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="10" fill="#1b1d21" stroke="{colour}" stroke-width="2"/>',
           f'<text x="{x+18}" y="{y+32}" font-family="DejaVu Sans" font-size="20" font-weight="bold" fill="{colour}">{html.escape(title)}</text>']
    for i, line in enumerate(lines):
        fill = ACC if " $ gotg " in line else FG
        out.append(f'<text x="{x+18}" y="{y+66+i*line_h}" font-family="{FONT}" font-size="14" fill="{fill}" xml:space="preserve">{html.escape(line)}</text>')
    out.append(f'<text x="{x+18}" y="{y+h-14}" font-family="DejaVu Sans" font-size="14" fill="{DIM}">{html.escape(legend)}</text>')
    return out, h

def svg(parts, w, h, name):
    body = "\n".join(parts)
    (viz / f"{name}.svg").write_text(f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{w}" height="{h}"><rect width="100%" height="100%" fill="{BG}"/>{body}</svg>')

before = (viz / "before.txt").read_text().splitlines()[:3]
after = [l for l in (viz / "after.txt").read_text().splitlines()]
W = 1600
a, ha = term(before, 30, 80, 560, "Before (master): each machine alone",
             "gotg has no machines command; each machine finds its own update later", "#c0504d")
b, hb = term(after, 620, 80, 950, "After (this PR): ask the deck, it waits out a game, then updates",
             "real client + real service; deck's `gotg update self` stubbed to move its pin", "#5fae5f")
head = [f'<text x="30" y="48" font-family="DejaVu Sans" font-size="26" font-weight="bold" fill="{FG}">gotg machines — an update offered to your other machines</text>']
svg(head + a + b, W, 80 + max(ha, hb) + 30, "machines-cli")

def png(name):
    return "data:image/png;base64," + base64.b64encode((viz / name).read_bytes()).decode()
pw, ph = 760, 475
parts = [f'<text x="30" y="48" font-family="DejaVu Sans" font-size="26" font-weight="bold" fill="{FG}">The picker after Update GOTG</text>',
         f'<text x="30" y="80" font-family="DejaVu Sans" font-size="16" fill="{DIM}">Before (master): the picker restarted straight into the grid; nothing was said about other machines (no such screen existed).</text>']
for i, (name, title, legend) in enumerate([
    ("after-ask.png", "After: the question, one machine at a time", "A yes · B no · Y every one; gpu-node (the cluster pod) is shown, never asked"),
    ("after-status.png", "After: the answers come back on the same screen", "deck said yes and is in a game; laptop was a no (a sample list fed to the real model and draw code)"),
]):
    x = 30 + i * (pw + 40)
    parts += [f'<text x="{x}" y="122" font-family="DejaVu Sans" font-size="20" font-weight="bold" fill="#5fae5f">{html.escape(title)}</text>',
              f'<image x="{x}" y="136" width="{pw}" height="{ph}" xlink:href="{png(name)}"/>',
              f'<rect x="{x}" y="136" width="{pw}" height="{ph}" fill="none" stroke="#5fae5f" stroke-width="2"/>',
              f'<text x="{x}" y="{136+ph+26}" font-family="DejaVu Sans" font-size="14" fill="{DIM}">{html.escape(legend)}</text>']
svg(parts, 30 + 2 * (pw + 40), 136 + ph + 50, "machines-picker")
