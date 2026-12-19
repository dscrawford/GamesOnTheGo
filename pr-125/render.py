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
    lh, cw, pad, colw = 19, 7.6, 20, 760
    lines = [p.read_text().splitlines() for _, p in cols]
    h = 90 + lh * max(map(len, lines)) + 60
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{2 * colw + 3 * pad}" height="{h}">',
             f'<rect width="100%" height="100%" fill="{BG}"/>',
             f'<text x="{pad}" y="30" fill="{FG}" font-family="DejaVu Sans" font-size="18" font-weight="bold">'
             "A desktop with only GTA VI's larp and vodka built: what it advertises, and what it does</text>"]
    for i, ((title, _), ls) in enumerate(zip(cols, lines)):
        x = pad + i * (colw + pad)
        parts.append(f'<rect x="{x}" y="45" width="{colw}" height="{h - 90}" rx="8" fill="#0d0d12"/>')
        parts.append(f'<text x="{x + 12}" y="70" fill="{FG}" font-family="DejaVu Sans" font-size="15" font-weight="bold">{title}</text>')
        for j, line in enumerate(ls):
            color = FG if line.startswith("$") else DIM
            if '"installed": true' in line and "variant=" not in ls[j - 1] and i == 0:
                color = BAD
            if "not installed on desktop" in line:
                color = BAD if i == 0 else OK
            if '"installed": false' in line or "plays it" in line or (line.startswith("  xboxseries/") and i == 1):
                color = OK if i == 1 else color
            parts.append(f'<text x="{x + 12}" y="{95 + j * lh}" fill="{color}" font-family="DejaVu Sans Mono" font-size="12.5" xml:space="preserve">{html.escape(line)}</text>')
    parts.append(f'<text x="{pad}" y="{h - 18}" fill="{DIM}" font-family="DejaVu Sans" font-size="13">'
                 "Legend: red = the contradiction (advertised installed, refused not installed); green = advertised state and the claim check agree. "
                 "Output of viz/host_capture.sh run against each checkout.</text></svg>")
    to_png("".join(parts), V / "pr124-host-builds.png")


def chooser():
    shots = [("Before (master): desk · ready — then refused", V / "before-plain.png"),
             ("After: Mods: vanilla → desk · installs first", V / "after-plain.png"),
             ("After: Mods: vodka → desk · ready", V / "after-vodka.png")]
    pad, top = 20, 80
    sizes = [png_size(p) for _, p in shots]
    w = sum(s[0] for s in sizes) + pad * (len(shots) + 1)
    h = top + max(s[1] for s in sizes) + 50
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{w}" height="{h}">',
             f'<rect width="100%" height="100%" fill="{BG}"/>',
             f'<text x="{pad}" y="32" fill="{FG}" font-family="DejaVu Sans" font-size="20" font-weight="bold">'
             "Website ▸ game ▸ Stream: a desktop with only the larp and vodka mods built</text>"]
    x = pad
    for (title, p), (sw, sh) in zip(shots, sizes):
        data = base64.b64encode(p.read_bytes()).decode()
        parts.append(f'<text x="{x}" y="{top - 14}" fill="{FG}" font-family="DejaVu Sans" font-size="15" font-weight="bold">{html.escape(title)}</text>')
        parts.append(f'<image x="{x}" y="{top}" width="{sw}" height="{sh}" xlink:href="data:image/png;base64,{data}"/>')
        x += sw + pad
    parts.append(f'<text x="{pad}" y="{h - 18}" fill="{DIM}" font-family="DejaVu Sans" font-size="13">'
                 "Legend: the repo's tests/web mock and each checkout's static files; usa.game_00 stands in for GTA VI, desk for the desktop. "
                 "Before, the host folded the mods into the plain key.</text></svg>")
    to_png("".join(parts), V / "pr125-website-mods.png")


terminal()
chooser()
