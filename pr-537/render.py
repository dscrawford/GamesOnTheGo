"""Before/after keyboard maps for the browser player, from EmulatorJS 4.2.3's emulator.js and GOTG's play_keys.json.

argv: emulator.js, play_keys.json, out.svg, systems...
"""
import json, re, sys
from html import escape

ejs, table_path, out = sys.argv[1:4]
systems = sys.argv[4:]
src = open(ejs).read()
block = src[src.index("initControlVars() {"):src.index("this.keyMap = {")]
stock = {int(i): v for i, v in re.findall(r'(\d+): \{\s*"value": "([^"]*)"', block.split("1: {},")[0])}
table = json.load(open(table_path))

def gotg(system):
    e = table["systems"][system]
    rows = e["controls"] + table["hotkeys"]
    out = {}
    for label, ids in rows:
        ids = ids if isinstance(ids, list) else [ids]
        arrows = ["↑", "←", "↓", "→"] if len(ids) == 4 else [""]
        for a, i in zip(arrows, ids):
            short = {"C-buttons": "C", "Left stick": "LS", "Right stick": "RS", "Quick save": "Q.save", "Quick load": "Q.load", "Swap disk (FDS)": "Disk", "Microphone": "Mic", "D-pad": "Pad"}.get(label, label)
            out[i] = (e.get("keys", {}).get(str(i), table["keys"][str(i)]), f"{short} {a}".strip())
    return out

def before(system):
    labels = {i: l for i, (_, l) in gotg(system).items()}
    return {i: (stock[i], labels[i]) for i in labels if stock.get(i)}

ROWS = [
    [("escape", "Esc", 1), *[(f"f{n}", f"F{n}", 1) for n in range(1, 13)]],
    [*[(c, c.upper(), 1) for c in "1234567890"], ("backspace", "Bksp", 2)],
    [("tab", "Tab", 1.5), *[(c, c.upper(), 1) for c in "qwertyuiop"]],
    [("caps lock", "Caps", 1.75), *[(c, c.upper(), 1) for c in "asdfghjkl"], ("enter", "Enter", 2.25)],
    [("shift", "Shift", 2.25), *[(c, c.upper(), 1) for c in "zxcvbnm"]],
    [("ctrl", "Ctrl", 1.5), ("alt", "Alt", 1.25), ("space", "Space", 6)],
]
ARROWS = {"up arrow": (1, 0, "↑"), "left arrow": (0, 1, "←"), "down arrow": (1, 1, "↓"), "right arrow": (2, 1, "→")}
RESERVED = {"tab", "escape", "f1", "f3", "f5", "f6", "f7", "f11", "f12", "ctrl", "alt", "shift"}
U = 46

def board(x0, y0, binds, title, legend):
    by_key = {}
    for i, (k, label) in binds.items():
        by_key.setdefault(k, []).append(label)
    parts = [f'<text x="{x0}" y="{y0 - 30}" font-size="20" font-weight="700" fill="#eee">{escape(title)}</text>',
             f'<text x="{x0}" y="{y0 - 10}" font-size="13" fill="#aaa">{escape(legend)}</text>']
    def cap(x, y, w, key, face):
        labels = by_key.get(key, [])
        clash = len(labels) > 1
        fill = "#5a1f1f" if clash else ("#1f4a7a" if labels else ("#2a2a2a" if key not in RESERVED else "#3a2a10"))
        stroke = "#ff6b6b" if clash or (labels and key in RESERVED) else "#555"
        parts.append(f'<rect x="{x}" y="{y}" width="{w * U - 4}" height="{U - 4}" rx="5" fill="{fill}" stroke="{stroke}" stroke-width="{3 if stroke != "#555" else 1}"/>')
        parts.append(f'<text x="{x + 5}" y="{y + 14}" font-size="11" fill="#999">{escape(face)}</text>')
        for n, l in enumerate(labels[:2]):
            parts.append(f'<text x="{x + (w * U - 4) / 2}" y="{y + 28 + n * 11}" font-size="{11 if len(l) < 9 else 9}" font-weight="700" fill="#fff" text-anchor="middle">{escape(l)}</text>')
    for r, row in enumerate(ROWS):
        x = x0 + (r == 0) * 0
        for key, face, w in row:
            cap(x, y0 + r * U, w, key, face)
            x += w * U
    ax, ay = x0 + 14.5 * U, y0 + 4 * U
    for key, (cx, cy, face) in ARROWS.items():
        cap(ax + cx * U, ay + cy * U, 1, key, face)
    return parts

W, H = 18 * U + 60, len(systems) * 2 * (7 * U + 70) + 90
parts = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">',
         f'<rect width="{W}" height="{H}" fill="#111"/>',
         f'<text x="30" y="40" font-size="24" font-weight="700" fill="#eee">Browser player: keyboard, before and after</text>',
         f'<text x="30" y="64" font-size="13" fill="#aaa">Blue: bound to a control. Red outline: two controls on one key, or a key the browser keeps. Amber: kept by the browser.</text>']
y = 140
for s in systems:
    b, a = before(s), gotg(s)
    unbound = sorted({l for i, (_, l) in a.items()} - {l for _, l in b.values()})
    parts += board(30, y, b, f"Before: {s}, EmulatorJS 4.2.3's stock keys", f"{len(b)} of {len(a)} controls bound" + (f"; unbound: {', '.join(unbound)}" if unbound else ""))
    y += 7 * U + 70
    parts += board(30, y, a, f"After: {s}, play_keys.json", f"{len(a)} of {len(a)} controls bound, WASD moves, IJKL face buttons")
    y += 7 * U + 70
parts.append("</svg>")
open(out, "w").write("\n".join(parts))
