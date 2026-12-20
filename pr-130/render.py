"""Render the PR visuals: terminal captures (#124) and website chooser screenshots (#125) to PNG via SVG."""
import base64, html, struct, subprocess, sys
from pathlib import Path

V = Path(__file__).parent
BG, FG, DIM, BAD, OK = "#16161d", "#e6e6ea", "#9a9aa6", "#ff6b6b", "#5fd38d"


def png_size(p):
    d = p.read_bytes()[16:24]
    return struct.unpack(">II", d)


def to_png(svg, out):
    (V / "tmp.svg").write_text(svg)
    subprocess.run(["rsvg-convert", "-o", str(out), str(V / "tmp.svg")], check=True)


def terminal():
    cols = [("Before (master 415c382)", V / "term-master.txt"), ("After (#124)", V / "term-GamesOnTheGo.txt")]


V = Path(__file__).parent


def img(p, x, y):
    w, h = png_size(p)
    data = base64.b64encode(p.read_bytes()).decode()
    return f'<image x="{x}" y="{y}" width="{w}" height="{h}" xlink:href="data:image/png;base64,{data}"/>', w, h


def text(x, y, s, fill=FG, size=15, bold=False):
    weight = ' font-weight="bold"' if bold else ""
    return f'<text x="{x}" y="{y}" fill="{fill}" font-family="DejaVu Sans Mono" font-size="{size}"{weight} xml:space="preserve">{html.escape(s)}</text>'


cols = [("Before (master 116e2f9)", V / "before.png", V / "picker-master.txt", BAD),
        ("After (this PR)", V / "after.png", V / "picker-GamesOnTheGo.txt", OK)]
pad, top = 24, 90
parts, x, height = [], pad, 0
for title, shot, rows, colour in cols:
    image, w, h = img(shot, x, top + 30)
    parts.append(text(x, top, title, colour, 18, True))
    parts.append(text(x, top + 22, "website ▸ GTA VI ▸ Stream", DIM, 13))
    parts.append(image)
    y = top + 30 + h + 40
    parts.append(text(x, y, "picker ▸ GTA VI (gotg_ui.menu.Menu)", DIM, 13))
    for line in rows.read_text().splitlines():
        y += 21
        parts.append(text(x, y, line, colour if line.startswith(">") or "Mods: " in line else FG))
    height = max(height, y)
    x += w + pad * 2
W, H = x - pad, height + 60
head = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{W}" height="{H}">',
        f'<rect width="100%" height="100%" fill="{BG}"/>',
        text(pad, 36, "GTA VI's Mods: choice starts on a build that runs", FG, 20, True),
        text(pad, 62, "Before, it started on vanilla, which exits by itself after ~32 s. After: games/xboxseries/world.grand_theft_auto_vi.json says plain does not run; default vodka.", DIM, 13)]
to_png("".join(head + parts) + f'<text x="{pad}" y="{H - 20}" fill="{DIM}" font-family="DejaVu Sans" font-size="13">The desk has plain, larp and vodka built, as the live desktop had after the website Install. Shots: shots3.py; rows: picker_rows.py.</text></svg>', V / "pr-default-mod.png")
