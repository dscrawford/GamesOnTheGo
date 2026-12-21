"""Every N64 control the overlay draws reaches that N64 input through RetroArch.

Each link is read from its own source, none restated here:
  the drawing          config/controllers/n64.yaml `anchors:`
  clone -> RetroPad    danstick's Control::retroarch_key, and a layout's overrides
  RetroPad -> RetroPad the environment's remap
  RetroPad -> N64      mupen64plus-next's inputGetKeys, with alt-map off

Usage: retroarch-n64-pads.py <n64.yaml> <danstick src> <core src> <env.json>
"""

import json
import re
import sys
from pathlib import Path

# libretro.h
RETROPAD = {
    "b": 0,
    "y": 1,
    "select": 2,
    "start": 3,
    "up": 4,
    "down": 5,
    "left": 6,
    "right": 7,
    "a": 8,
    "x": 9,
    "l": 10,
    "r": 11,
    "l2": 12,
    "r2": 13,
}
NAME = {v: k for k, v in RETROPAD.items()}
# The core's BUTTONS fields, as the drawing names them.
N64 = {
    "A_BUTTON": "A",
    "B_BUTTON": "B",
    "START_BUTTON": "Start",
    "Z_TRIG": "Z",
    "R_TRIG": "R",
    "L_TRIG": "L",
    "U_DPAD": "Up",
    "D_DPAD": "Down",
    "L_DPAD": "Left",
    "R_DPAD": "Right",
}
# Right stick to C buttons (CSTICK_* masks name BUTTONS bits 9..11 by value),
# left stick to the Control Stick, both read as analog.
ANALOG = {
    "r_y_minus": "C-Up",
    "r_y_plus": "C-Down",
    "r_x_minus": "C-Left",
    "r_x_plus": "C-Right",
    "l_x_minus": "X-Axis/Lo",
    "l_x_plus": "X-Axis/Hi",
    "l_y_minus": "Y-Axis/Lo",
    "l_y_plus": "Y-Axis/Hi",
}


def anchors(path):
    out, on = {}, False
    for line in Path(path).read_text().splitlines():
        if line.startswith("anchors:"):
            on = True
        elif on and re.match(r"^  [a-z_]+: ", line):
            k, v = line.strip().split(": ", 1)
            out[k] = v
        elif on and line and not line.startswith((" ", "#")):
            on = False
    return out


def _table(text, fn):
    body = text[text.index(f"fn {fn}") :]
    body = body[: body.index("\n    }\n")]
    return dict(re.findall(r'Control::(\w+) => "([a-z0-9_]+)"', body))


def danstick_keys(src, layout):
    """Canonical control -> the RetroArch autoconfig key danstick writes for it."""
    text = (src / "rust/crates/danstick-core/src/control.rs").read_text()
    name = _table(text, "as_str")
    key = _table(text, "retroarch_key")
    keys = {name[v]: key[v] for v in key}
    data = json.loads((src / f"rust/crates/danstick-core/data/layouts/{layout}.json").read_text())
    for control in data["controls"]:
        if control.get("retroarch"):
            keys[control["canonical"]] = control["retroarch"]
    return keys


def core_table(core_src):
    """RetroPad id -> N64 input, from the non-alternate branch of inputGetKeys."""
    c = (core_src / "custom/mupen64plus-core/plugin/emulate_game_controller_via_libretro.c").read_text()
    c = c[c.index("Keys->R_DPAD") :]
    c = c[: c.index("// C buttons")]
    common = c[: c.index("if (alternate_mapping)")]
    plain = c[c.index("else", c.index("if (alternate_mapping)")) :]
    # Without C-button mode held: the mode's own branch is R2 held.
    plain = plain[: plain.index("if (cbuttons_mode)")] + plain[plain.index("else", plain.index("if (cbuttons_mode)")) :]
    table = {}
    pattern = r"Keys->(\w+)\s*=\s*!!\(\(ret & \(1 <<\s*RETRO_DEVICE_ID_JOYPAD_(\w+)\)\)\)"
    for chunk in (common, plain):
        for field, pad in re.findall(pattern, chunk):
            table[RETROPAD[pad.lower()]] = N64[field]
    rest = (core_src / "custom/mupen64plus-core/plugin/emulate_game_controller_via_libretro.c").read_text()
    assert "RETRO_DEVICE_INDEX_ANALOG_RIGHT" in rest and "CSTICK_UP" in rest, "the C buttons left the right stick"
    return table


def main(yaml, danstick, core, env):
    danstick, core = Path(danstick), Path(core)
    env = json.loads(Path(env).read_text())
    assert env["coreOptions"].get("mupen64plus-alt-map") == "False", "alt-map is not pinned off"
    remap = {
        RETROPAD[k.split("_btn_")[1]]: int(v) for k, v in env["remap"].items() if k.startswith("input_player1_btn_")
    }
    for n in (2, 3, 4):
        mine = {k.replace("player1", f"player{n}"): v for k, v in env["remap"].items() if "player1_" in k}
        assert all(env["remap"].get(k) == v for k, v in mine.items()), f"player {n} is remapped differently"
    table = core_table(core)
    drawn = anchors(yaml)
    assert len(drawn) == 18, drawn
    failed = []
    # An N64 walk, and a pad walked only generically (danstick's universal
    # scope, the same keys as its 360 clone): the clone's controls are the same
    # in both, and only danstick's layout overrides differ.
    for layout in ("n64", "generic"):
        keys = danstick_keys(danstick, layout)
        for control, want in drawn.items():
            key = keys.get(control)
            got = None
            if key:
                stem = key.removeprefix("input_").removesuffix("_btn")
                if stem in ANALOG:
                    got = ANALOG[stem]
                elif stem in RETROPAD:
                    got = table.get(remap.get(RETROPAD[stem], RETROPAD[stem]))
            if got != want:
                failed.append(f"  {layout} walk: {control} (drawn as {want}) -> {key} -> {got}")
            else:
                print(f"{layout:8} {control:17} {key:22} -> {got}")
    if failed:
        print("N64 controls that do not reach what the drawing says:\n" + "\n".join(failed), file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:5]))
