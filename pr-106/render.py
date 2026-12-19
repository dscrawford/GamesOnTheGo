"""Before/after of the browser player's left stick -> D-pad, from the repo at two refs."""
import json, math, subprocess, sys, tempfile
from pathlib import Path

repo, before, after, out = sys.argv[1:5]

def show(ref, path):
    r = subprocess.run(["git", "-C", repo, "show", f"{ref}:{path}"], capture_output=True, text=True)
    return r.stdout if r.returncode == 0 else None

POSITIONS = [("rest", 0, 0), ("up", 0, -1), ("up-right", .7, -.7), ("right", 1, 0), ("down-right", .7, .7),
             ("down", 0, 1), ("down-left", -.7, .7), ("left", -1, 0), ("up-left", -.7, -.7), ("nudge 0.3", .3, 0)]

DRIVER = """
globalThis.window = globalThis; require(process.argv[2]);
const pos = JSON.parse(process.argv[3]); let axes = [0,0,0,0];
const nav = { getGamepads: () => [{ id:"pad", index:0, connected:true, mapping:"standard", timestamp:0, axes,
  buttons: Array.from({length:17}, () => ({pressed:false,touched:false,value:0})) }] };
window.GotgStick.install(nav);
console.log(JSON.stringify(pos.map(([x,y]) => { axes=[x,y,0,0];
  return [12,13,14,15].filter(i => nav.getGamepads()[0].buttons[i].pressed); })));
"""

def pressed(ref):
    src = show(ref, "src/gotg/service/static/play/stick.js")
    if src is None:  # no stick.js: EmulatorJS sees the raw pad, whose D-pad buttons the stick never touches
        return [[] for _ in POSITIONS]
    d = Path(tempfile.mkdtemp())
    (d / "stick.js").write_text(src); (d / "drv.js").write_text(DRIVER)
    r = subprocess.run(["node", str(d / "drv.js"), str(d / "stick.js"), json.dumps([[x, y] for _, x, y in POSITIONS])],
                       capture_output=True, text=True, check=True)
    return json.loads(r.stdout)

def systems(ref):
    data = json.loads(show(ref, "src/gotg/service/play_systems.json"))["browser"]
    return [(slug, bool(e.get("stick_dpad"))) for slug, e in data.items()]

ON, OFF, STICK, INK, DIM = "#f5a524", "#3a3f4b", "#4cc9f0", "#eeeeee", "#9aa0aa"
CELL, W = 112, 112 * len(POSITIONS) + 40

def dpad(cx, cy, lit):
    arm = {12: (0, -1), 13: (0, 1), 14: (-1, 0), 15: (1, 0)}
    s = f'<rect x="{cx-9}" y="{cy-9}" width="18" height="18" fill="{OFF}"/>'
    for b, (dx, dy) in arm.items():
        x, y = cx + dx * 18 - 9, cy + dy * 18 - 9
        s += f'<rect x="{x}" y="{y}" width="18" height="18" rx="3" fill="{ON if b in lit else OFF}"/>'
    return s

def stick(cx, cy, x, y):
    return (f'<circle cx="{cx}" cy="{cy}" r="22" fill="none" stroke="{DIM}" stroke-width="2"/>'
            f'<circle cx="{cx + x*16:.1f}" cy="{cy + y*16:.1f}" r="7" fill="{STICK}"/>')

def row(y0, title, ref):
    lit = pressed(ref)
    s = f'<text x="20" y="{y0}" fill="{INK}" font-size="20" font-weight="bold">{title}</text>'
    n_moving = sum(1 for p in lit if p)
    s += f'<text x="{W-20}" y="{y0}" fill="{DIM}" font-size="14" text-anchor="end">stick positions that move the D-pad: {n_moving}/{len(POSITIONS)}</text>'
    for i, ((name, x, y), p) in enumerate(zip(POSITIONS, lit)):
        cx = 20 + CELL * i + CELL / 2
        s += stick(cx, y0 + 45, x, y) + dpad(cx, y0 + 125, p)
        s += f'<text x="{cx}" y="{y0+180}" fill="{DIM}" font-size="13" text-anchor="middle">{name}</text>'
    sy = y0 + 210
    s += f'<text x="20" y="{sy}" fill="{DIM}" font-size="13">stick_dpad (play_systems.json):</text>'
    for j, (slug, on) in enumerate(systems(ref)):
        x = 230 + j * 92
        s += (f'<rect x="{x}" y="{sy-15}" width="84" height="22" rx="5" fill="{ON if on else OFF}"/>'
              f'<text x="{x+42}" y="{sy+1}" fill="{"#111" if on else DIM}" font-size="13" text-anchor="middle">{slug}</text>')
    return s

H = 560
svg = (f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{H}" font-family="DejaVu Sans">'
       f'<rect width="100%" height="100%" fill="#16181d"/>'
       + row(36, "Before: the left stick, in the browser player (EmulatorJS, standard pad)", before)
       + f'<line x1="20" x2="{W-20}" y1="262" y2="262" stroke="{OFF}"/>'
       + row(300, "After: the left stick also presses the D-pad", after)
       + f'<text x="20" y="{H-14}" fill="{DIM}" font-size="13">Legend: blue dot = left stick position; orange arm = D-pad button EmulatorJS sees pressed (stick.js run in node at each ref). N64 keeps its analog stick.</text>'
       + '</svg>')
Path(out).with_suffix(".svg").write_text(svg)
subprocess.run(["rsvg-convert", "-o", out, str(Path(out).with_suffix(".svg"))], check=True)
