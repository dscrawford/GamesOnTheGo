"""Every button a controller file names reaches that console button, on every emulator path.

A seat with no walk of its own plays as the pad's own controls, and a walked
one as the controls danstick walked: either way the clone's SDL element c is
danstick's control c, which config/controllers/<name>.yaml says the console
calls "<label>". What each emulator does with element c is read from what a
launch writes (tests/client/golden/pads, which pads-golden.bats holds to the
client's real output) and, for RetroArch, from each core's own descriptors.

Usage: pad-faces.py <controllers dir> <goldens dir> <retroarch.json>
"""

import json
import re
import sys
from pathlib import Path

# SDL's game-controller button and axis indices, as danstick names them.
SDL_BUTTONS = [
    "a", "b", "x", "y", "back", "guide", "start", "leftstick", "rightstick",
    "leftshoulder", "rightshoulder", "dpup", "dpdown", "dpleft", "dpright",
]  # fmt: skip
SDL_AXES = ["leftx", "lefty", "rightx", "righty", "lefttrigger", "righttrigger"]
# A raw xpad joystick (what ares and melonDS read): its own button and axis order.
XPAD_BUTTONS = [
    "a", "b", "x", "y", "leftshoulder", "rightshoulder", "back", "start", "guide", "leftstick", "rightstick",
]  # fmt: skip
XPAD_AXES = ["leftx", "lefty", "lefttrigger", "rightx", "righty", "righttrigger"]
HAT = {1: "dpup", 2: "dpright", 4: "dpdown", 8: "dpleft"}


def axis_control(name, sign):
    """An axis's half as danstick names it: `lefttrigger`, `rightstick_up`."""
    if name.endswith("trigger"):
        return name if sign != "-" else None
    stick, along = name[:-1], name[-1]
    return (
        f"{stick}stick_" + {("x", "-"): "left", ("x", "+"): "right", ("y", "-"): "up", ("y", "+"): "down"}[along, sign]
    )


def norm(label):
    """'D-pad up' / 'D-Pad Up' / 'Up' -> 'up'; 'B (right face)' -> 'b'."""
    label = re.sub(r"\s*\(.*\)$", "", label).strip().lower()
    label = re.sub(r"^d-pad ", "", label)
    return {"left shoulder": "l", "right shoulder": "r"}.get(label, label)


def blocks(path):
    """The flat `key: value` blocks of a controller file (stdlib: no yaml here)."""
    out, block = {}, None
    for line in Path(path).read_text().splitlines():
        line = line.split(" #")[0].rstrip()
        if not line or line.lstrip().startswith("#"):
            continue
        if not line.startswith(" "):
            key, _, value = line.partition(":")
            block = key.strip()
            out[block] = value.strip() if value.strip() else {}
        elif isinstance(out.get(block), dict):
            key, _, value = line.strip().partition(":")
            out[block][key.strip()] = value.strip()
    return out


def controllers(directory):
    """Platform -> (file name, {console button: {controls}})."""
    found = {}
    for path in sorted(Path(directory).glob("*.yaml")):
        spec = blocks(path)
        wants = {}
        for control, label in spec.get("controls", {}).items():
            wants.setdefault(norm(label), set()).add(control)
        for control, like in spec.get("also", {}).items():
            for controls in wants.values():
                if like in controls:
                    controls.add(control)
        for platform in spec.get("platforms", "[]").strip("[]").split(","):
            if platform.strip():
                found[platform.strip()] = (path.name, wants)
    return found


def golden(path):
    """The one-player half of a golden: (header, {file: text})."""
    text = Path(path).read_text().split("### 4 player(s)")[0]
    header = json.loads(text.splitlines()[0].split(" ", 2)[2])
    files = {}
    for part in text.split("\n## ")[1:]:
        name, _, body = part.partition("\n")
        files[name] = body
    return header, files


def section(text, name):
    """One [section] of an ini file."""
    m = re.search(rf"^\[{re.escape(name)}\]\n(.*?)(?=^\[|\Z)", text, re.S | re.M)
    return m.group(1) if m else ""


def ini(text):
    return dict(re.findall(r"^([^=\n]+?)\s*=\s*(.*)$", text, re.M))


# Dolphin's SDL backend names a standard element by position.
DOLPHIN = {
    "Button S": "a", "Button E": "b", "Button W": "x", "Button N": "y",
    "Shoulder L": "leftshoulder", "Shoulder R": "rightshoulder",
    "Trigger L": "lefttrigger", "Trigger R": "righttrigger",
    "Start": "start", "Back": "back", "Select": "back",
    "Pad N": "dpup", "Pad S": "dpdown", "Pad W": "dpleft", "Pad E": "dpright",
}  # fmt: skip


def dolphin(files):
    pad = ini(section(next((t for n, t in files.items() if n.endswith("GCPadNew.ini")), ""), "GCPad1"))
    heard = {}
    for key, value in pad.items():
        m = re.fullmatch(r"(Buttons|D-Pad|Triggers)/(\w+)", key)
        if not m:
            continue
        button = {"Triggers": {"L": "l", "R": "r"}}.get(m.group(1), {}).get(m.group(2), m.group(2).lower())
        heard[button] = {DOLPHIN[e] for e in re.findall(r"`([^`]+)`", value) if e in DOLPHIN}
    return heard


RYUJINX = {
    "A": "a", "B": "b", "X": "x", "Y": "y", "LeftShoulder": "leftshoulder", "RightShoulder": "rightshoulder",
    "LeftTrigger": "lefttrigger", "RightTrigger": "righttrigger", "Minus": "back", "Plus": "start",
    "DpadUp": "dpup", "DpadDown": "dpdown", "DpadLeft": "dpleft", "DpadRight": "dpright",
}  # fmt: skip


def ryujinx(files):
    config = json.loads(next(t for n, t in files.items() if n.endswith("Config.json")))
    seat = config["input_config"][0]
    heard = {}
    for half in ("left_joycon", "right_joycon"):
        for key, value in seat[half].items():
            button = key.removeprefix("button_").removeprefix("dpad_")
            if button in ("sl", "sr"):
                continue
            heard[button] = {RYUJINX[value]} if value in RYUJINX else set()
    return heard


def azahar(files):
    controls = ini(section(next(t for n, t in files.items() if n.endswith("qt-config.ini")), "Controls"))
    heard = {}
    for key, value in controls.items():
        m = re.fullmatch(r"profiles\\1\\button_(\w+)", key)
        if not m:
            continue
        b = re.search(r"button:(\d+)", value)
        a = re.search(r"axis:(\d+),direction:([+-])", value)
        hit = SDL_BUTTONS[int(b.group(1))] if b else axis_control(SDL_AXES[int(a.group(1))], a.group(2)) if a else None
        heard[m.group(1)] = {hit} if hit else set()
    return heard


def melonds(files):
    pad = json.loads(next(t for n, t in files.items() if n.endswith("melonds-pad.json")))
    heard = {}
    for key, value in pad.items():
        m = re.fullmatch(r"Instance0\.Joystick\.(\w+)", key)
        if not m:
            continue
        low = value & 0xFFFF
        hit = HAT.get(low & 0xF) if low & 0x100 else XPAD_BUTTONS[low] if low < len(XPAD_BUTTONS) else None
        heard[m.group(1).lower()] = {hit} if hit else set()
    return heard


PCSX2 = {
    "FaceSouth": "a", "FaceEast": "b", "FaceWest": "x", "FaceNorth": "y", "Back": "back", "Start": "start",
    "LeftShoulder": "leftshoulder", "RightShoulder": "rightshoulder",
    "+LeftTrigger": "lefttrigger", "+RightTrigger": "righttrigger",
    "DPadUp": "dpup", "DPadDown": "dpdown", "DPadLeft": "dpleft", "DPadRight": "dpright",
}  # fmt: skip


def pcsx2(files):
    pad = ini(section(next(t for n, t in files.items() if n.endswith("PCSX2.ini")), "Pad1"))
    return {k.lower(): {PCSX2[v.split("/", 1)[1]]} for k, v in pad.items() if "/" in v and v.split("/", 1)[1] in PCSX2}


# Cemu: VPADController.h ButtonId, and api/Controller.h's Buttons2 (0-31 SDL's buttons, then these).
CEMU_VPAD = [
    None, "a", "b", "x", "y", "l", "r", "zl", "zr", "plus", "minus", "up", "down", "left", "right",
]  # fmt: skip
CEMU_EXTRA = {42: "lefttrigger", 43: "righttrigger"}


def cemu(files):
    xml = next(t for n, t in files.items() if n.endswith("controller0.xml"))
    heard = {}
    for mapping, button in re.findall(r"<mapping>(\d+)</mapping>\s*<button>(\d+)</button>", xml):
        mapping, button = int(mapping), int(button)
        if mapping < len(CEMU_VPAD) and CEMU_VPAD[mapping]:
            hit = SDL_BUTTONS[button] if button < len(SDL_BUTTONS) else CEMU_EXTRA.get(button)
            heard.setdefault(CEMU_VPAD[mapping], set()).update({hit} if hit else set())
    return heard


def ares(files):
    bml = next(t for n, t in files.items() if n.endswith("settings.bml"))
    heard = {}
    for name, value in re.findall(r"^\s+([\w-]+): (.*)$", bml, re.M):
        hits = set()
        for group, index, half in re.findall(r"/0/(\d)/(\d+)(?:/(Hi|Lo))?", value):
            group, index = int(group), int(index)
            if group == 3:
                hits.add(XPAD_BUTTONS[index])
            elif group == 1:
                hits.add(
                    {(0, "Lo"): "dpleft", (0, "Hi"): "dpright", (1, "Lo"): "dpup", (1, "Hi"): "dpdown"}[index, half]
                )
            elif group == 0 and axis_control(XPAD_AXES[index], "+" if half == "Hi" else "-"):
                hits.add(axis_control(XPAD_AXES[index], "+" if half == "Hi" else "-"))
        heard[name.lower()] = hits
    return heard


RETROPAD = ["b", "y", "select", "start", "up", "down", "left", "right", "a", "x", "l", "r", "l2", "r2", "l3", "r3"]


def retroarch(files, platform, cores):
    profile = ini(next(t for n, t in files.items() if "/autoconfig/" in n))
    if platform not in cores:
        return None
    remap, descriptors = cores[platform]["remap"], cores[platform]["descriptors"]
    heard = {}
    for slot, name in enumerate(RETROPAD):
        hit = None
        if f"input_{name}_btn" in profile:
            hit = SDL_BUTTONS[int(profile[f"input_{name}_btn"].strip('"'))]
        elif f"input_{name}_axis" in profile:
            axis = profile[f"input_{name}_axis"].strip('"')
            hit = axis_control(SDL_AXES[int(axis[1:])], axis[0])
        delivered = int(remap.get(f"input_player1_btn_{name}", slot))
        label = descriptors.get(RETROPAD[delivered])
        if hit and label:
            heard.setdefault(norm(label), set()).add(hit)
    return heard


def core_descriptors(source):
    """A libretro core's port-0 RetroPad -> label table, its first one."""
    table = {}
    for path in sorted(Path(source).rglob("libretro*.c*")):
        for rid, label in re.findall(
            r"\{\s*(?:0|port),\s*RETRO_DEVICE_JOYPAD,\s*0,\s*RETRO_DEVICE_ID_JOYPAD_(\w+),\s*\"([^\"]+)\"",
            path.read_text(errors="replace"),
        ):
            if rid.lower() in RETROPAD and not label.startswith(("Turbo", "(")):
                table.setdefault(rid.lower(), label)
    return table


READERS = {
    "dolphin": dolphin,
    "ryujinx": ryujinx,
    "azahar": azahar,
    "melonds": melonds,
    "pcsx2": pcsx2,
    "cemu": cemu,
    "ares": ares,
}


def main(controller_dir, golden_dir, retroarch_json):
    wanted = controllers(controller_dir)
    cores = {
        p: {"remap": c["remap"], "descriptors": core_descriptors(c["src"])}
        for p, c in json.loads(Path(retroarch_json).read_text()).items()
    }
    wrong, checked, passed_over = [], 0, []
    for path in sorted(Path(golden_dir).glob("*.txt")):
        header, files = golden(path)
        platform = path.stem.split("-")[1]
        emulator = header.get("emulator")
        if header.get("nativePort") or platform not in wanted or not emulator:
            passed_over.append(f"{path.stem} (a native port: n64-port-pads checks the seeds it has)")
            continue
        yaml_name, wants = wanted[platform]
        heard = retroarch(files, platform, cores) if emulator == "retroarch" else READERS[emulator](files)
        if heard is None:
            passed_over.append(f"{path.stem} (retroarch-n64-pads checks mupen64plus-next)")
            continue
        heard = {norm(k): v for k, v in heard.items()}
        named = {c: b for b, controls in wants.items() for c in controls}
        for button, controls in sorted(wants.items()):
            if button not in heard:
                continue
            checked += 1
            # A second way to a button is fine (a stick as the D-pad), unless it is
            # a control the file names as another button this emulator also has.
            stray = {c for c in heard[button] - controls if named.get(c, button) != button and named[c] in heard}
            if not controls <= heard[button] or stray:
                wrong.append(
                    f"{path.stem}: {yaml_name} says {sorted(controls)} is {button.upper()}, "
                    f"but {emulator} gives {button.upper()} {sorted(heard[button]) or 'nothing'}"
                )
    for line in passed_over:
        print(f"passed over: {line}")
    print(f"{checked} buttons checked")
    for line in wrong:
        print(f"WRONG {line}")
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
