"""Plan the 2026-12-30 example names with one checkout's indexer; print id per source."""
import sys, tempfile, inspect
sys.path.insert(0, sys.argv[1])
from pathlib import Path
from gotg.indexer.planner import plan_source
from gotg.indexer.rules import load

SETS = {
    "Sega - Mega Drive - Genesis": ["Tetris (Japan).zip", "Tetris (Japan) (Mega Drive Mini).zip"],
    "Nintendo - Game Boy Advance": ["Card e-Reader (Japan).zip", "Card e-Reader+ (Japan).zip",
        "Golden Sun - The Lost Age (USA, Europe).zip", "Golden Sun - Die Vergessene Epoche (Germany).zip",
        "Golden Sun - La Edad Perdida (Spain).zip"],
    "Nintendo - Game Boy": ["Cool Hand (Europe).zip", "Cool Hand (Europe) (Fr,De).zip"],
    "Nintendo - Nintendo 3DS (Decrypted)": ["Ace Combat 3D - Cross Rumble (Japan).zip", "Ace Combat 3D - Cross Rumble+ (Japan).zip"],
}
# What the catalog holds today (pre-#464 picks).
HELD_IDS = {"Cool Hand (Europe) (Fr,De).zip": "eur.cool_hand", "Card e-Reader (Japan).zip": "jpn.card_e_reader",
    "Ace Combat 3D - Cross Rumble (Japan).zip": "jpn.ace_combat_3d_cross_rumble",
    "Golden Sun - La Edad Perdida (Spain).zip": "eur.golden_sun_la_edad_perdida"}
HELD = set(HELD_IDS)
root = Path(tempfile.mkdtemp())
takes_held = "held" in inspect.signature(plan_source).parameters
for set_name, files in SETS.items():
    d = root / "T" / set_name; d.mkdir(parents=True)
    for f in files: (d / f).write_bytes(f.encode())
    held = frozenset(str(d / h) for h in HELD if h in files)
    ops = plan_source(d, root / "G", load(), **({"held": held} if takes_held else {}))
    ids = {}
    for o in ops:
        if o.action in ("hardlink", "extract", "convert"): ids.setdefault(o.entry_id, []).append(Path(o.src).name)
    for f in files:
        mine = [i for i, srcs in ids.items() if f in srcs]
        if not mine:
            print(f"  {f:<50} -> (not planned){'   HELD ID DROPPED' if f in HELD_IDS else ''}"); continue
        clash = len(ids[mine[0]]) > 1
        takes = any(i == mine[0] and h != f for h, i in HELD_IDS.items())
        print(f"  {f:<50} -> {mine[0]}{'   COLLISION' if clash else '   TAKES A HELD ID' if takes else ''}")
