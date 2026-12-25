"""Before/after: where a GameCube walk files L, R and Z, and what Dolphin hears from each."""
import base64, re, sys, yaml

before_dir, after_dir, dolphin_rs, out = sys.argv[1:5]
# Dolphin's SDL input -> the gamepad field behind it (Dolphin SDLGamepad.h).
FIELD = {"Trigger L": "lefttrigger", "Trigger R": "righttrigger",
         "Shoulder L": "leftshoulder", "Shoulder R": "rightshoulder"}
src = open(dolphin_rs).read().split("pub const BINDINGS")[1].split("];")[0]
reads = {}
for key, value in re.findall(r'\("(Buttons/Z|Triggers/L|Triggers/R)", "`([^`]+)`"\)', src):
    reads[FIELD[value]] = key.split("/")[1]

def panel(d, x0, title):
    svg = open(f"{d}/gamecube.svg").read()
    spec = yaml.safe_load(open(f"{d}/gamecube.yaml"))
    vb = [float(v) for v in re.search(r'viewBox="([^"]+)"', svg).group(1).split()]
    W, H = 520, 520 * vb[3] / vb[2]
    sx = W / vb[2]
    img = base64.b64encode(svg.encode()).decode()
    parts = [f'<text x="{x0+W/2}" y="34" font-size="22" font-weight="bold" text-anchor="middle">{title}</text>',
             f'<image x="{x0}" y="50" width="{W}" height="{H}" href="data:image/svg+xml;base64,{img}"/>']
    rows, ok = [], 0
    shown = [(cid, lab) for cid, lab in spec["controls"].items() if lab in ("L", "R", "Z")]
    for i, (cid, label) in enumerate(shown):
        m = re.search(rf'id="anchor-{cid}" cx="([\d.]+)" cy="([\d.]+)"', svg)
        heard = reads.get(cid, "nothing")
        good = heard == label
        ok += good
        colour = "#1a9e3a" if good else "#d62728"
        if m:
            cx, cy = x0 + (float(m.group(1)) - vb[0]) * sx, 50 + (float(m.group(2)) - vb[1]) * sx
            parts.append(f'<circle cx="{cx}" cy="{cy}" r="11" fill="{colour}" stroke="white" stroke-width="2"/>'
                         f'<text x="{cx}" y="{cy+5}" font-size="13" font-weight="bold" fill="white" text-anchor="middle">{label}</text>')
        y = 50 + H + 34 + i * 28
        parts.append(f'<text x="{x0+10}" y="{y}" font-size="17" fill="{colour}" font-family="DejaVu Sans Mono">'
                     f'{label}: walked as {cid:<13} → Dolphin hears {heard}</text>')
    parts.append(f'<text x="{x0+10}" y="{50+H+34+len(shown)*28+6}" font-size="16">{ok} of {len(shown)} shoulder buttons reach the game as themselves</text>')
    return parts, 50 + H + 34 + len(shown) * 28 + 30

a, h = panel(before_dir, 20, "Before: GameCube walk vs Dolphin's bindings")
b, _ = panel(after_dir, 580, "After: GameCube walk vs Dolphin's bindings")
legend = ('<text x="20" y="{y}" font-size="15" fill="#444">Dots: anchors in config/controllers/gamecube.yaml on gamecube.svg.</text>'
          '<text x="20" y="{y2}" font-size="15" fill="#444">Green: Dolphin (danstick dolphin.rs BINDINGS) hears the button it was walked as. Red: it does not.</text>').format(y=h + 4, y2=h + 26)
doc = (f'<svg xmlns="http://www.w3.org/2000/svg" width="1120" height="{h+44}" font-family="DejaVu Sans">'
       f'<rect width="100%" height="100%" fill="white"/>{"".join(a+b)}{legend}</svg>')
open(out, "w").write(doc)
