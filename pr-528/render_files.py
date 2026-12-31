"""Before/after of GTA VI's Files table, and the runtime-file route, from the PR branch's own files."""
import base64, struct, sys
from html import escape
from pathlib import Path

def size(p):
    return struct.unpack(">II", Path(p).read_bytes()[16:24])

def img(p, x, y):
    w, h = size(p)
    data = base64.b64encode(Path(p).read_bytes()).decode()
    return f'<image x="{x}" y="{y}" width="{w}" height="{h}" href="data:image/png;base64,{data}"/>'

pad, top = 24, 100
cells = [("Before: Mods = darner, names only, no links", "files-before.png"),
         ("After: Mods = vodka, every file a link", "files-after-vodka.png"),
         ("After: Mods = darner, its runtime files too", "files-after-darner.png")]
col = max(size(p)[0] for _, p in cells)
out, y = [], top
for i, (title, p) in enumerate(cells):
    x = pad + (i % 2) * (col + pad)
    if i == 2:
        y = top + max(size(cells[0][1])[1], size(cells[1][1])[1]) + 50
    out.append(f'<text x="{x}" y="{y - 10}" class="t">{escape(title)}</text>{img(p, x, y)}')
y += size(cells[2][1])[1] + 50
out.append(f'<text x="{pad}" y="{y}" class="t">After: one runtime file at a time (this checkout\'s service, Nix-built runtime)</text>')
lines = Path(sys.argv[1]).read_text().splitlines()
for j, line in enumerate(lines):
    out.append(f'<text x="{pad}" y="{y + 24 + j * 17}" class="m" xml:space="preserve">{escape(line)}</text>')
H, W = y + 40 + len(lines) * 17, pad * 3 + col * 2
Path("files.svg").write_text(f'''<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}">
<style>.h{{font:bold 22px DejaVu Sans;fill:#eee}} .t{{font:bold 15px DejaVu Sans;fill:#9cf}} .m{{font:13px DejaVu Sans Mono;fill:#ddd}} .l{{font:13px DejaVu Sans;fill:#aaa}}</style>
<rect width="100%" height="100%" fill="#16161a"/>
<text x="{pad}" y="32" class="h">Files: every file downloads alone, and a picked mod's runtime files are listed too</text>
<text x="{pad}" y="54" class="l">Legend: the opened Files table from each branch's tests/web mock (125 middle rows folded); underlined = a download link.</text>
{"".join(out)}</svg>''')
