"""Before/after #33: what Dolphin hears from a Bluetooth Xbox-style pad with no walk."""
import re, sys
before, after, dolphin_rs, out = sys.argv[1:5]
# evdev code -> what it is on these pads (abs bits 30627)
SOURCE = {10: "LT  (ABS_BRAKE)", 9: "RT  (ABS_GAS)", 2: "right stick X (ABS_Z)",
          5: "right stick Y (ABS_RZ)", 0: "left stick X (ABS_X)", 1: "left stick Y (ABS_Y)"}
# clone (xpad layout) code -> the SDL name Dolphin's SDL backend gives it
SDL = {0: "Left X", 1: "Left Y", 2: "Trigger L", 3: "Right X", 4: "Right Y", 5: "Trigger R"}
src = open(dolphin_rs).read().split("pub const BINDINGS")[1].split("];")[0]
reads = {}
for key, value in re.findall(r'\("([^"]+)", "([^"]+)"\)', src):
    for name in re.findall(r"`([^`]+)`", value):
        base = name.rstrip("+-")
        group = key.split("/")[0]
        label = {"Triggers": key.split("/")[1].replace("-Analog", "") + " (trigger)", "C-Stick": "C-stick",
                 "Main Stick": "Main stick"}.get(group, key)
        reads.setdefault(base, label)

def rows(path):
    res = []
    for line in open(path):
        parts = line.split()
        code, outs = int(parts[0]), (parts[2].split(",") if len(parts) > 2 else [])
        clone = [int(o.split("=")[0]) for o in outs]
        heard = sorted({reads.get(SDL[c], "nothing") for c in clone}) or ["nothing"]
        res.append((SOURCE[code], ", ".join(SDL[c] for c in clone) or "—", " / ".join(heard)))
    return res

def panel(path, x0, title):
    r = rows(path)
    ok = sum(1 for *_, h in r if h != "nothing")
    p = [f'<text x="{x0}" y="36" font-size="22" font-weight="bold">{title}</text>',
         f'<text x="{x0}" y="66" font-size="14" fill="#555">pad input</text>',
         f'<text x="{x0+250}" y="66" font-size="14" fill="#555">clone sends</text>',
         f'<text x="{x0+380}" y="66" font-size="14" fill="#555">Dolphin GC hears</text>']
    for i, (s, c, h) in enumerate(r):
        y = 94 + i * 28
        col = "#1a9e3a" if h != "nothing" else "#d62728"
        for dx, text in ((0, s), (250, c), (380, h)):
            p.append(f'<text x="{x0+dx}" y="{y}" font-size="15" fill="{col}">{text}</text>')
    p.append(f'<text x="{x0}" y="{94+len(r)*28+8}" font-size="16">{ok} of {len(r)} pad inputs reach the game</text>')
    return p, 94 + len(r) * 28 + 8

a, h = panel(before, 20, "Before: no-walk Bluetooth pad (f8be935)")
b, _ = panel(after, 640, "After: no-walk Bluetooth pad (9f0e741)")
leg = (f'<text x="20" y="{h+34}" font-size="14" fill="#444">Rows: danstick-core xbox::Translator with no walk, fed the 8BitDo Ultimate 2 as the Deck reported it '
       f'(abs bits 30627); "Dolphin hears" from danstick dolphin.rs BINDINGS.</text>'
       f'<text x="20" y="{h+56}" font-size="14" fill="#444">Green: reaches a GameCube control. Red: the clone sends nothing for it.</text>')
open(out, "w").write(f'<svg xmlns="http://www.w3.org/2000/svg" width="1260" height="{h+74}" font-family="DejaVu Sans">'
                     f'<rect width="100%" height="100%" fill="white"/>{"".join(a+b)}{leg}</svg>')
