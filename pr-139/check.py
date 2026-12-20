import json, sys, re
sys.path.insert(0, "/workspace/GamesOnTheGo/src/client/steam")
import libretro as L
from pathlib import Path
systems = json.load(open("/workspace/GamesOnTheGo/src/client/data/libretro-playlists.json"))
systems = systems.get("playlists", systems)
cache = Path("/workspace/cls/cache"); cache.mkdir(exist_ok=True)
idx = {}
for line in open("samples.txt"):
    p, t = line.rstrip("\n").split("|")
    s = systems[p]
    if s not in idx: idx[s] = L.load_index(L.DEFAULT_BASE_URL, s, cache)
    names = idx[s]
    hit = L.find(names, t, "usa.x")
    words = [w for w in re.findall(r"[a-z0-9]+", L.normalize(t)) if len(w) > 3][:2]
    near = [n for n in names if all(w in L.normalize(n) for w in words)][:3] if words else []
    print(f"{p:8} {'HIT ' if hit else 'none'} {t[:50]:50} | {hit or ''} | near: {near}")
