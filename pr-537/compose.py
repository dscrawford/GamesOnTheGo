"""Side-by-side page screenshots, titled; argv: out.svg then (title, legend, png) triples."""
import base64, struct, sys
out, rest = sys.argv[1], sys.argv[2:]
items = [rest[i:i + 3] for i in range(0, len(rest), 3)]
S = 0.5
def size(p):
    d = open(p, "rb").read(24); return struct.unpack(">II", d[16:24])
cells, x, H = [], 20, 0
for title, legend, png in items:
    w, h = size(png); w, h = w * S, h * S
    data = base64.b64encode(open(png, "rb").read()).decode()
    cells.append(f'<text x="{x}" y="34" font-size="18" font-weight="700" fill="#eee">{title}</text>'
                 f'<text x="{x}" y="54" font-size="12" fill="#aaa">{legend}</text>'
                 f'<image x="{x}" y="66" width="{w}" height="{h}" href="data:image/png;base64,{data}"/>'
                 f'<rect x="{x}" y="66" width="{w}" height="{h}" fill="none" stroke="#444"/>')
    x += w + 20; H = max(H, h)
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{x}" height="{H + 86}" font-family="DejaVu Sans">'
                     f'<rect width="100%" height="100%" fill="#1a1a1a"/>{"".join(cells)}</svg>')
