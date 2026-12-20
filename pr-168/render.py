"""Render PR 168's before/after panel from the captured files."""
import json, sys, html, pathlib

d = pathlib.Path(sys.argv[1])
before = json.loads((d / "ac-master.json").read_text())
after = json.loads((d / "ac-feat_acgc-nookery-1.0.json").read_text())
btree = (d / "before-tree.txt").read_text().splitlines()
atree = (d / "after-tree.txt").read_text().splitlines()
log = [l for l in (d / "launch.log").read_text().splitlines() if l.startswith("first 1.0 run")]
globs = (d / "globs.txt").read_text().splitlines()

def block(title, lines, color):
    return title, lines, color

def manifest(m):
    return [f"launch: {m['bin']} {' '.join(m['args'])}",
            "saves:    " + ", ".join(m["saves"]),
            "settings: " + (", ".join(m["settings"]) or "-")]

left = [("Before: 0.9.3 env (master)", manifest(before) + ["", "state dir before a launch:"] + btree, "#555")]
right = [("After: Nookery 1.0 env (this PR)", manifest(after) + ["", "same state dir after the first 1.0 launch:"] + atree + [""] + log, "#1a7f37")]
bottom = ("A bundle pushed by a 1.0 machine, pulled elsewhere (client's saves_matches_globs):", globs)

W, lh, pad = 1700, 19, 16
def height(lines): return (len(lines) + 2) * lh + pad
colh = max(height(left[0][1]), height(right[0][1]))
H = 60 + colh + height(bottom[1]) + 60
out = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans Mono" font-size="13">',
       f'<rect width="{W}" height="{H}" fill="white"/>',
       '<text x="16" y="30" font-family="DejaVu Sans" font-size="20" font-weight="bold">Animal Crossing: ACGC 0.9.3 → Nookery 1.0: launch, save layout, and what a stale machine does</text>']
def panel(x, y, w, title, lines, color, hl=()):
    h = (len(lines) + 2) * lh
    out.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="#f6f8fa" stroke="{color}" stroke-width="2" rx="6"/>')
    out.append(f'<text x="{x+10}" y="{y+lh+2}" font-family="DejaVu Sans" font-weight="bold" font-size="15" fill="{color}">{html.escape(title)}</text>')
    for i, l in enumerate(lines):
        fill = "#cf222e" if "REFUSE" in l else ("#1a7f37" if any(k in l for k in hl) else "#24292f")
        out.append(f'<text x="{x+10}" y="{y+(i+2)*lh+4}" fill="{fill}" xml:space="preserve">{html.escape(l)}</text>')
panel(16, 50, W//2 - 24, *left[0])
panel(W//2 + 8, 50, W//2 - 24, *right[0], hl=("nookery/", "first 1.0"))
panel(16, 60 + colh, W - 32, bottom[0], bottom[1], "#9a6700")
out.append(f'<text x="16" y="{H-18}" font-family="DejaVu Sans" font-size="13" fill="#57606a">Legend: green = new in 1.0; red = refused. The ISO and Wine prefix are deleted, acgc/save is kept untouched as the 0.9.3 copy, and a 0.9.3 machine refuses a nookery/ bundle instead of misreading it.</text>')
out.append("</svg>")
(d / "save-layout.svg").write_text("\n".join(out))
