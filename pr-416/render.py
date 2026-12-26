"""Before/after: which console button each pad face button reaches, read from the repo's files."""

import importlib.util
import json
import re
import subprocess
import sys
from pathlib import Path

before, after, out = (Path(a) for a in sys.argv[1:4])
here = Path(__file__).parent
spec = importlib.util.spec_from_file_location("pf", after / "nix/checks/pad-faces.py")
pf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pf)
FACES = [("a", "A (bottom)"), ("b", "B (right)"), ("x", "X (left)"), ("y", "Y (top)")]
SDL = {0: "a", 1: "b", 2: "x", 3: "y"}
DIRS = {"SOUTH": 0, "EAST": 1, "WEST": 2, "NORTH": 3}
N64 = {"A": "A", "B": "B", "C_LEFT": "C-left", "C_RIGHT": "C-right", "C_UP": "C-up", "C_DOWN": "C-down"}


def gc(tree):
    heard = pf.dolphin(pf.golden(tree / "tests/client/golden/pads/env-gamecube.txt")[1])
    return {f: sorted(b.upper() for b, cs in heard.items() if f in cs and b in "abxy") for f, _ in FACES}


def recomp(seed):
    block = (here / "input_mapping.cpp").read_text().split("default_n64_mappings_controller")[1].split("};")[0]
    inputs = {}
    for line in block.splitlines():
        m = re.search(r"GameInput::(\w+),", line)
        if m:
            inputs[m.group(1)] = [DIRS[d] for d in re.findall(r"BUTTON_(SOUTH|EAST|WEST|NORTH)", line)]
    for name, fields in json.loads(seed.read_text())["profiles"][0]["mappings"].items():
        inputs[name] = [f["input_id"] for f in fields if f["input_type"] == 3 and f["input_id"] in SDL]
    return {f: [N64[n] for n, ids in inputs.items() if n in N64 and any(SDL[i] == f for i in ids)] for f, _ in FACES}


def lus(tree):
    text = (tree / "src/client/env/emulators/harkinian.nix").read_text()
    got = {f: [] for f, _ in FACES}
    for name, ids in re.findall(r"^\s+(\w+) = \{ mask = \d+; b = \[ ([\d ]+) \]; \};", text, re.M):
        for i in map(int, ids.split()):
            if i in SDL:
                got[SDL[i]].append(name)
    return got


cols = ["GameCube on Dolphin", "N64 recomps (Trinity, DK64, SK2)", "N64 libultraship ports"]
data = {
    "Before": [gc(before), recomp(here / "recomp-before.json"), lus(before)],
    "After": [gc(after), recomp(here / "recomp-after.json"), lus(after)],
}

W, ROW, X0 = 1240, 46, 150
colw = (W - X0 - 20) / 3
svg = [
    '<rect width="100%" height="100%" fill="#fff"/>',
    '<text x="20" y="38" font-size="24" font-weight="bold">What each pad face button reaches in the game</text>',
    '<text x="20" y="66" fill="#555">From the pad goldens, the recomp seed over RecompFrontend\'s defaults,'
    " and harkinian.nix. Orange: what this PR changes.</text>",
]
y = 90
for label in ("Before", "After"):
    title = "Before: development" if label == "Before" else "After: this PR"
    svg.append(f'<text x="20" y="{y + 26}" font-size="21" font-weight="bold">{title}</text>')
    y += 40
    svg.append(f'<text x="20" y="{y + 28}" font-weight="bold">Pad button</text>')
    for i, c in enumerate(cols):
        svg.append(f'<text x="{X0 + i * colw + 14}" y="{y + 28}" font-weight="bold">{c}</text>')
    y += ROW
    for f, name in FACES:
        svg.append(f'<text x="20" y="{y + 29}">{name}</text>')
        for i in range(3):
            v = data[label][i][f]
            changed = data["Before"][i][f] != data["After"][i][f]
            fill = ("#ffd8a8" if label == "After" else "#f1f3f5") if changed else "#fff"
            svg.append(
                f'<rect x="{X0 + i * colw + 4}" y="{y + 4}" width="{colw - 8}" height="{ROW - 8}"'
                f' rx="6" fill="{fill}" stroke="#ced4da"/>'
            )
            svg.append(f'<text x="{X0 + i * colw + 14}" y="{y + 29}">{" + ".join(v) if v else "nothing"}</text>')
        y += ROW
    y += 24
head = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans" font-size="17">'
out.write_text("\n".join([head, *svg, "</svg>"]))
subprocess.run(["rsvg-convert", "-o", str(out.with_suffix(".png")), str(out)], check=True)
