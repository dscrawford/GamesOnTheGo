"""The Keys panel for every browser system, stacked in two columns; argv: out.svg dir platforms..."""
import base64, json, struct, sys
out, d, plats = sys.argv[1], sys.argv[2], sys.argv[3:]
sysmap = json.load(open("/workspace/GamesOnTheGo/src/gotg/service/play_systems.json"))["browser"]
def size(p):
    b = open(p, "rb").read(24); return struct.unpack(">II", b[16:24])
cols, y, parts, colw = [20, 0], [70, 70], [], 0
sizes = [size(f"{d}/{p}-keys.png") for p in plats]
colw = max(w for w, _ in sizes) + 20
for i, p in enumerate(plats):
    c = i % 2; x = 20 + c * colw
    w, h = sizes[i]
    data = base64.b64encode(open(f"{d}/{p}-keys.png", "rb").read()).decode()
    parts.append(f'<text x="{x}" y="{y[c] + 16}" font-size="15" font-weight="700" fill="#eee">After: {p} (EmulatorJS {sysmap[p]["system"]})</text>'
                 f'<image x="{x}" y="{y[c] + 24}" width="{w}" height="{h}" href="data:image/png;base64,{data}"/>')
    y[c] += h + 44
W, H = 20 + 2 * colw, max(y) + 10
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="#111"/>'
  f'<text x="20" y="32" font-size="22" font-weight="700" fill="#eee">The Keys panel under each browser system</text>'
  f'<text x="20" y="54" font-size="13" fill="#aaa">Screenshots of /play/ on this branch (Chromium, mock service), drawn by keys.js from play_keys.json.</text>{"".join(parts)}</svg>')
