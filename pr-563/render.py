"""Before/after of GTA VI's builds, from each tree's own picker code and files."""
import json, re, subprocess, sys
from pathlib import Path

def facts(tree):
    sys.path[:0] = [f"{tree}/src/ui"]
    for m in [m for m in sys.modules if m.startswith("gotg_ui")]:
        del sys.modules[m]
    from gotg_ui.catalog import Game
    from gotg_ui import variants
    sys.path[:2] = []
    env = Path(tree) / "src/client/env"
    gta = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="GTA VI", handler="directory")
    names, _ = variants.listed(gta, env)
    plain, default = variants.plain_and_default(gta, names, env)
    files = sorted(p.name.split(".")[2] for p in (env / "games/xboxseries").glob("world.grand_theft_auto_vi.*.nix"))
    darner = (env / "games/xboxseries/world.grand_theft_auto_vi.darner.nix").read_text()
    budget = "computed (1 GB under free)" if "_card_budget" in darner else "Darner's own Auto"
    emus = (Path(tree) / "nix/windows/emulators/default.nix").read_text()
    win = "vodka" if (env / "games/xboxseries/world.grand_theft_auto_vi.vodka.nix").exists() and "vodka" in emus else "darner"
    return [("Builds in the flake", ", ".join(files)), ("Picker / Steam offer", ", ".join(names)),
            ("Default", default), ("Windows gotg.exe runs", win), ("Darner video memory", budget),
            ("GTA VI saves live in", "larp's set")]

def panel(y, title, rows, colour):
    out = [f'<text x="30" y="{y}" font-size="34" font-weight="bold" fill="{colour}">{title}</text>']
    for i, (k, v) in enumerate(rows):
        yy = y + 55 + i * 46
        out.append(f'<text x="40" y="{yy}" font-size="28" fill="#333">{k}</text>')
        out.append(f'<text x="470" y="{yy}" font-size="28" font-weight="bold" fill="#111">{v}</text>')
    return out

before, after = facts(sys.argv[1]), facts(sys.argv[2])
h = 2 * (80 + 46 * len(before)) + 90
body = panel(50, "Before (development)", before, "#a33") + panel(50 + 80 + 46 * len(before) + 40, "After (this PR)", after, "#2a6")
svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="1100" height="{h}" font-family="DejaVu Sans"><rect width="100%" height="100%" fill="white"/>' + "".join(body) + f'<text x="30" y="{h-20}" font-size="20" fill="#666">Read from each branch\'s src/client/env and gotg_ui.variants.listed (pr-visuals render.py).</text></svg>'
Path(sys.argv[3]).write_text(svg)
