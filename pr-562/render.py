"""Before/after: the build GTA VI starts on, per graphics card, from each tree's own picker code and files."""

import subprocess
import sys
from pathlib import Path

TREES = {"Before (development)": Path("/workspace/viz/dev"), "After (this PR)": Path("/workspace/GamesOnTheGo")}
CARDS = [("amd", "AMD (RX 9070 XT, Steam Deck)"), ("nvidia", "NVIDIA"), ("intel", "Intel"), ("unknown", "No card found")]
PROBE = """
import os, sys
from pathlib import Path
from gotg_ui.catalog import Game
from gotg_ui.variants import listed, plain_and_default
os.environ["GOTG_UI_ENV"] = str(Path(sys.argv[1]) / "src/client/env")
os.environ["GOTG_GPU_VENDOR"] = sys.argv[2]
os.environ["GOTG_DRM_DIR"] = "/nonexistent"
gta = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="GTA VI", handler="directory")
names = tuple(n for n in listed(gta)[0] if n != "emulate")
print(plain_and_default(gta, names)[1], ",".join(names))
"""


def starts_on(tree: Path, card: str) -> tuple[str, str]:
    out = subprocess.run(
        [sys.executable, "-c", PROBE, str(tree), card],
        env={"PYTHONPATH": f"{tree}/src/ui:{tree}/src", "PATH": "/usr/bin:/bin"},
        capture_output=True, text=True, check=True,
    ).stdout.split()
    return out[0], out[1]


W, ROW = 1100, 64
parts, y = [], 0
for title, tree in TREES.items():
    rows = [(label, *starts_on(tree, card)) for card, label in CARDS]
    builds = rows[0][2].replace(",", ", ")
    parts.append(f'<text x="30" y="{y + 60}" font-size="38" font-weight="bold" fill="#111">{title}</text>')
    parts.append(f'<text x="30" y="{y + 100}" font-size="24" fill="#555">GTA VI builds: {builds}</text>')
    y += 125
    for label, build, _ in rows:
        colour = "#1a7f37" if build == "pengvin" else "#444"
        parts.append(f'<rect x="30" y="{y}" width="{W - 60}" height="{ROW - 8}" rx="10" fill="#f3f4f6"/>')
        parts.append(f'<text x="55" y="{y + 38}" font-size="28" fill="#111">{label}</text>')
        parts.append(f'<text x="{W - 55}" y="{y + 38}" font-size="30" font-weight="bold" fill="{colour}" text-anchor="end">plays {build}</text>')
        y += ROW
    y += 30
legend = "Legend: the build Play starts on with no star, worked out by each tree's own picker code and GTA VI files."
parts.append(f'<text x="30" y="{y + 10}" font-size="20" fill="#555">{legend}</text>')
y += 40
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="{W}" height="{y}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>{"".join(parts)}</svg>'
Path(sys.argv[1]).write_text(svg)
