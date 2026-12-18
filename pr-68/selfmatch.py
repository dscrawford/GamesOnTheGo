"""Per platform: how many retail libretro boxes the matcher finds through the importer's own title and id."""
import functools, json, sys
from pathlib import Path
repo = Path(sys.argv[1]); data = Path(sys.argv[2])
sys.path[:0] = [str(repo / "src/client/steam"), str(repo / "src")]
import libretro
from gotg.indexer import plan as pl
libretro.normalize = functools.lru_cache(None)(libretro.normalize)

PLATFORM = {"Nintendo_-_Nintendo_3DS": "3ds", "Nintendo_-_Nintendo_DS": "nds", "Sony_-_PlayStation_2": "ps2",
            "Sony_-_PlayStation": "psx", "Nintendo_-_Game_Boy_Advance": "gba"}
out = {}
for f in sorted(data.glob("*.json")):
    tree = json.load(open(f))
    assert not tree.get("truncated"), f
    listed = [e["path"][14:-4] for e in tree["tree"] if e["path"].startswith("Named_Boxarts/") and e["path"].endswith(".png")]
    retail = lost = 0
    for name in listed:
        # libretro writes No-Intro's "&" as "_"; the importer sees the "&".
        p = pl.parse(name.replace(" _ ", " & ") + ".zip")
        if not p.valid or not p.is_retail:
            continue
        retail += 1
        lost += libretro.find(listed, pl._display_title(p), p.entry_id) is None
    out[PLATFORM[f.stem]] = {"retail": retail, "lost": lost}
print(json.dumps(out))
