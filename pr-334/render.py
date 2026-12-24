"""Before/after: what Party Board's aurora reads for each GameCube control GOTG walks."""
import subprocess, sys, yaml
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

repo = sys.argv[1]
layout = yaml.safe_load(open(f"{repo}/config/controllers/gamecube.yaml"))["controls"]
sed = f"{repo}/src/client/env/games/gamecube/partyboard-pads.sed"
# danstick's 360 clone line (danstick-core xbox::bindings, abbreviated to the controls in question).
line = "0300724d5e0400008e02000001000000,danstick Player 1,leftshoulder:b4,rightshoulder:b5,lefttrigger:+a2,righttrigger:+a5,"
after = subprocess.run(["sed", "-E", "-f", sed], input=line, capture_output=True, text=True).stdout.strip()
# aurora@5143394 lib/dolphin/pad/pad.cpp, 360 defaults: Z = RB button, L/R = trigger axes.
aurora = {"rightshoulder": "Z", "lefttrigger": "L", "righttrigger": "R"}

def reads(mapping):
    fields = dict(f.split(":") for f in mapping.split(",")[2:] if ":" in f)
    by_input = {v: k for k, v in fields.items()}
    out = []
    for control in ("leftshoulder", "rightshoulder", "righttrigger"):
        clone_input = dict(f.split(":") for f in line.split(",")[2:] if ":" in f)[control]
        sdl_name = by_input[clone_input]
        out.append(aurora.get(sdl_name, "nothing"))
    return out

rows = []
for control, b, a in zip(("leftshoulder", "rightshoulder", "righttrigger"), reads(line), reads(after)):
    rows.append([layout[control].split(" ")[0], control, b, a])

fig, ax = plt.subplots(figsize=(8, 2.4))
ax.axis("off")
table = ax.table(cellText=rows, colLabels=["GameCube", "walked onto (clone)", "Before: aurora reads", "After: aurora reads"],
                 loc="center", cellLoc="center")
table.scale(1, 1.8)
for (r, c), cell in table.get_celld().items():
    if r == 0:
        cell.set_text_props(weight="bold")
    elif c in (2, 3):
        ok = cell.get_text().get_text() == rows[r - 1][0]
        cell.set_facecolor("#d8f0d8" if ok else "#f6d5d5")
ax.set_title("Party Board: GameCube L / R / Z, before and after PR #334", weight="bold")
fig.text(0.5, 0.02, "Green: the game hears the button the overlay names. From gamecube.yaml, partyboard-pads.sed and aurora's 360 defaults.",
         ha="center", fontsize=8)
fig.savefig("lrz.png", dpi=130, bbox_inches="tight")
