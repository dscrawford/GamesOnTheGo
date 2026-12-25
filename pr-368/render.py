"""Before/after of what LB, RB, LT and RT press on each N64 path, read from the files beside it."""
import json, re, sys
from pathlib import Path

H = Path(sys.argv[1])
PADS = ["LB", "RB", "LT", "RT"]
SDL_B = {9: "LB", 10: "RB"}
SDL_A = {4: "LT", 5: "RT"}
ELEM = {"leftshoulder": "LB", "rightshoulder": "RB", "lefttrigger": "LT", "righttrigger": "RT"}


def empty():
    return {p: [] for p in PADS}


def ares(path):
    out = empty()
    for n64, el in json.loads((H / path).read_text())["Nintendo64"]["buttons"].items():
        for e in el if isinstance(el, list) else [el]:
            if e in ELEM:
                out[ELEM[e]].append(n64)
    return out


def mupen(remap):
    core = (H / "mupen.c").read_text()
    plain = core[core.index("else", core.index("if (alternate_mapping)")):]
    table = {m[1]: m[0] for m in re.findall(r"Keys->(\w+)\s*=\s*!!\(\(ret & \(1 <<\s*RETRO_DEVICE_ID_JOYPAD_(\w+)", core[core.index("Keys->R_DPAD"):core.index("if (alternate_mapping)")] + plain)}
    name = {"L_TRIG": "L", "R_TRIG": "R", "Z_TRIG": "Z"}
    pad = {"LB": "L", "RB": "R", "LT": "L2", "RT": "R2"}
    ids = {"l": 10, "r": 11, "l2": 12, "r2": 13}
    back = {v: k.upper() for k, v in ids.items()}
    out = empty()
    for p, rp in pad.items():
        rp = back.get(int(remap.get(f"input_player1_btn_{rp.lower()}", ids[rp.lower()])), rp)
        if rp == "R2" and "cbuttons_mode   = !!((ret & (1 << RETRO_DEVICE_ID_JOYPAD_R2)))" in core:
            out[p].append("C-button mode")
        elif rp in table:
            out[p].append(name.get(table[rp], table[rp]))
    return out


def lus_before():
    c = (H / "lus-defaults.cpp").read_text()
    out = empty()
    for btn, sdl in re.findall(r"\{ BTN_(\w+), \{ SDL_CONTROLLER_BUTTON_(\w+) \} \}", c):
        p = {"LEFTSHOULDER": "LB", "RIGHTSHOULDER": "RB"}.get(sdl)
        if p:
            out[p].append(btn)
    for btn, ax in re.findall(r"\{ BTN_(\w+), \{ \{ SDL_CONTROLLER_AXIS_TRIGGER(LEFT|RIGHT), 1 \} \} \}", c):
        out["LT" if ax == "LEFT" else "RT"].append(btn)
    return out


def lus_after():
    out = empty()
    for btn, ids in json.loads((H / "lus.json").read_text())["CVars"]["gControllers"]["Port1"]["Buttons"].items():
        name = btn.removesuffix("ButtonMappingIds")
        for i in filter(None, ids.split(",")):
            m = re.search(r"SDL(B|A)(\d+)", i)
            p = (SDL_B if m[1] == "B" else SDL_A).get(int(m[2]))
            if p:
                out[p].append(name)
    return out


def recomp_before():
    c = (H / "recomp-defaults.cpp").read_text()
    c = c[c.index("default_n64_mappings_controller"):c.index("TOGGLE_MENU", c.index("default_n64_mappings_controller"))]
    out = empty()
    for inp, fields in re.findall(r"\{ GameInput::(\w+),\s*\{(.*?)\} \}", c):
        for kind, what in re.findall(r"controller_(digital|analog)\(\s*SDL_CONTROLLER_(?:BUTTON|AXIS)_(\w+)", fields):
            p = {"LEFTSHOULDER": "LB", "RIGHTSHOULDER": "RB", "TRIGGERLEFT": "LT", "TRIGGERRIGHT": "RT"}.get(what)
            if p:
                out[p].append(inp.replace("_", "-"))
    return out


def recomp_after():
    before = recomp_before()
    maps = json.loads((H / "rc/.config/X/controls.json").read_text())["profiles"][0]["mappings"]
    out = {p: [b for b in v if b.replace("-", "_") not in maps] for p, v in before.items()}
    for inp, fields in maps.items():
        for f in fields:
            p = {3: SDL_B, 4: {k + 1: v for k, v in SDL_A.items()}}.get(f["input_type"], {}).get(f["input_id"])
            if p:
                out[p].append(inp.replace("_", "-"))
    return out


def sm64(text):
    out = empty()
    for key, *binds in (l.split() for l in text.splitlines() if l.startswith("key_")):
        for b in binds:
            v = int(b, 16)
            p = {0x1009: "LB", 0x100A: "RB", 0x101A: "LT", 0x101B: "RT"}.get(v)
            if p:
                out[p].append(key[4:].upper())
    return out


def sm64_after():
    # coopdx's defaults, with the lines the seed wrote in their place.
    seeded = (H / "sm.txt").read_text()
    keys = {l.split()[0] for l in seeded.splitlines()}
    return sm64("\n".join([l for l in sm64_lines() if l.split()[0] not in keys] + seeded.splitlines()))


def sm64_before():
    return sm64("\n".join(sm64_lines()))


def sm64_lines():
    c = (H / "sm64-configfile.c").read_text()
    lines = []
    for k, vals in re.findall(r"unsigned int configKey(L|R|Z)\[MAX_BINDS\]\s*=\s*\{([^}]*)\}", c):
        lines.append(f"key_{k.lower()} " + " ".join(v.strip()[2:] for v in vals.split(",")))
    return lines


ra_after = json.loads((H / "after-ra.json").read_text())["remap"]
ra_before = {k: v for k, v in ra_after.items() if "btn_r2" not in k}
rows = [
    ("RetroArch (mupen64plus-next)", "most N64 games, Mario Party combos", mupen(ra_before), mupen(ra_after)),
    ("ares", "emulate, Smash Remix", ares("before-ares.json"), ares("after-ares.json")),
    ("libultraship ports", "SoH, 2Ship, BattleShip, PaperBoat", lus_before(), lus_after()),
    ("N64Recomp ports", "DK64, Snowboard Kids 2, MP Trinity", recomp_before(), recomp_after()),
    ("sm64coopdx", "Super Mario 64 (+ co-op)", sm64_before(), sm64_after()),
]

W, rowh, top = 1280, 74, 120
cols = [40, 490, 650, 810, 970]
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{top + rowh * len(rows) * 2 + 90}" font-family="DejaVu Sans">',
       '<rect width="100%" height="100%" fill="#16181d"/>',
       '<text x="40" y="50" fill="#f2f2f2" font-size="28" font-weight="bold">N64: what a standard pad\'s shoulders and triggers press</text>',
       '<text x="40" y="84" fill="#9aa0a6" font-size="17">Before: upstream defaults (development) · After: this branch. Red = not L, R or Z as asked; green = changed to it.</text>']
y = top
for x, label in zip(cols[1:], PADS):
    svg.append(f'<text x="{x}" y="{y}" fill="#f2f2f2" font-size="20" font-weight="bold">{label}</text>')
want = {"LB": {"L"}, "RB": {"R"}, "LT": {"Z"}, "RT": {"Z"}}
for title, games, before, after in rows:
    for tag, m in (("Before", before), ("After", after)):
        y += rowh if tag == "Before" else rowh - 18
        if tag == "Before":
            svg.append(f'<text x="40" y="{y - 22}" fill="#f2f2f2" font-size="19" font-weight="bold">{title}</text>')
            svg.append(f'<text x="40" y="{y}" fill="#9aa0a6" font-size="14">{games}</text>')
        svg.append(f'<text x="372" y="{y - 8}" fill="#9aa0a6" font-size="16">{tag}</text>')
        for x, p in zip(cols[1:], PADS):
            v = m[p] or ["nothing"]
            ok = set(v) == want[p]
            colour = ("#5fd38d" if tag == "After" and set(before[p]) != set(v) else "#f2f2f2") if ok else "#ff6b6b"
            svg.append(f'<text x="{x}" y="{y - 8}" fill="{colour}" font-size="18">{" + ".join(v)}</text>')
    y += 8
    svg.append(f'<line x1="40" x2="{W - 40}" y1="{y}" y2="{y}" stroke="#2c3038"/>')
svg.append(f'<text x="40" y="{y + 40}" fill="#9aa0a6" font-size="15">Read by render.py from mupen64plus-next\'s inputGetKeys + the env remap, ares-pads.json, libultraship ControllerDefaultMappings.cpp + the seeded config,</text>')
svg.append(f'<text x="40" y="{y + 62}" fill="#9aa0a6" font-size="15">RecompFrontend input_mapping.cpp + the seeded controls.json, sm64coopdx configfile.c + sm64-binds.sh.</text>')
svg.append("</svg>")
Path(sys.argv[2]).write_text("\n".join(svg))
for t, _, b, a in rows:
    print(t, b, a)
