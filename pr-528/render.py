"""Before/after of GTA VI's page and zip, from each tree's mock server and this checkout's service."""
import base64, struct, sys
from html import escape
from pathlib import Path

def size(p):
    d = Path(p).read_bytes(); return struct.unpack(">II", d[16:24])

def img(p, x, y):
    w, h = size(p)
    return f'<image x="{x}" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{base64.b64encode(Path(p).read_bytes()).decode()}"/>', w, h

out, W, pad = [], 0, 24
y = 100
cells = [("Before: Mods = vodka", "before-vodka.png"), ("After: Mods = vodka (no Windows runtime)", "after-vodka.png"),
         ("Before: Mods = darner, Download ignores it", "before-darner.png"), ("After: Mods = darner", "after-darner.png")]
col = max(size(c[1])[0] for c in cells)
rowh = [max(size(cells[0][1])[1], size(cells[1][1])[1]), max(size(cells[2][1])[1], size(cells[3][1])[1])]
for i, (title, p) in enumerate(cells):
    r, c = divmod(i, 2)
    x = pad + c * (col + pad)
    yy = y + sum(rowh[:r]) + r * 50
    out.append(f'<text x="{x}" y="{yy - 10}" class="t">{escape(title)}</text>')
    out.append(img(p, x, yy)[0])
y2 = y + sum(rowh) + 2 * 50
listing = Path(sys.argv[1]).read_text().splitlines()
import re
keep = [l for l in listing if l.startswith(("$ GET /games", "200 ", "404 ")) or re.match(r"^ +[0-9]+  ", l)]
out.append(f'<text x="{pad}" y="{y2}" class="t">After: the zips this checkout streams (Nix-built runtime, stand-in dump)</text>')
for j, l in enumerate(keep):
    out.append(f'<text x="{pad}" y="{y2 + 24 + j * 17}" class="m" xml:space="preserve">{escape(l)}</text>')
H = y2 + 40 + len(keep) * 17
W = pad * 3 + col * 2
svg = f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">
<style>.h{{font:bold 22px DejaVu Sans;fill:#eee}} .t{{font:bold 15px DejaVu Sans;fill:#9cf}} .m{{font:13px DejaVu Sans Mono;fill:#ddd}} .l{{font:13px DejaVu Sans;fill:#aaa}}</style>
<rect width="100%" height="100%" fill="#16161a"/>
<text x="{pad}" y="32" class="h">Download follows the Mods choice and carries the mod's Windows runtime</text>
<text x="{pad}" y="54" class="l">Legend: screenshots of the game page from each branch's tests/web mock; listing from GET /games/xboxseries/world.grand_theft_auto_vi[?variant=].</text>
{"".join(out)}</svg>'''
Path("pr.svg").write_text(svg)
