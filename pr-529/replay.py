import urllib.request
B="https://raw.githubusercontent.com/dscrawford/GamesOnTheGo/51c51ca26d18/src/gotg/indexer/"
SRC={n:urllib.request.urlopen(B+n+".py",timeout=30).read().decode() for n in ("releases","ids","planner")}
import sys, types, sqlite3, os, collections, importlib
import gotg.indexer as pkg
import gotg.indexer.slugify, gotg.indexer.clones
def inject(name, src):
    m = types.ModuleType(f"gotg.indexer.{name}"); m.__package__ = "gotg.indexer"
    m.__file__ = pkg.__path__[0] + f"/{name}.py"
    sys.modules[m.__name__] = m; setattr(pkg, name, m); exec(compile(src, m.__file__, "exec"), m.__dict__)
inject("releases", SRC["releases"])
for k in [k for k in list(sys.modules) if k in ("gotg.indexer.plan", "gotg.indexer.planner", "gotg.indexer.ids")]: del sys.modules[k]
import gotg.indexer.plan as pl
inject("ids", SRC["ids"]); inject("planner", SRC["planner"])
from gotg.indexer.planner import plan_source
from gotg.indexer.ids import merge_sources, GAME_ACTIONS
from gotg.indexer.rules import load
from gotg.contract import is_extra
from pathlib import Path
c = sqlite3.connect("file:/state/catalog.db?mode=ro", uri=True)
rows = collections.defaultdict(set)
for plat, gid, name, path in c.execute("select platform,id,name,path from entry_file"):
    if not is_extra(name): rows[(plat, gid)].add(path)
held = frozenset(p for s in rows.values() for p in s)
R = Path("/data/Torrents"); rules = load()
planned = []
for s in sorted(os.listdir(R)):
    if not s.startswith(("Nintendo", "Sega")) or not (R / s).is_dir(): continue
    try: planned.append((R / s, plan_source(R / s, "/data/Games", rules, held=held)))
    except Exception as e: print("ERR", s, e)
planned = merge_sources(planned, held)
acts = collections.Counter(); out = collections.defaultdict(list)
for path, ops in planned:
    for op in ops:
        acts[op.action] += 1
        if op.action in GAME_ACTIONS:
            stored = rows.get((op.platform, op.entry_id))
            if stored is not None and op.src not in stored and not any(p.startswith(op.src + "/") for p in stored):
                out["would409"].append(f"{op.platform}/{op.entry_id} <- {Path(op.src).name} (stored {sorted(Path(p).name for p in stored)[:2]})")
            if stored is None: out["new"].append(f"{op.platform}/{op.entry_id} <- {Path(op.src).name}")
        if op.action == pl.ACTION_MANUAL: out["manual"].append(f"{op.platform} {Path(op.src).name}: {op.reason}")
        if op.action == pl.ACTION_SKIP and op.reason.startswith("same release"): out["merged"].append(f"{op.platform}/{op.entry_id} {Path(op.src).name}")
ids = collections.Counter((op.platform, op.entry_id) for _, ops in planned for op in ops if op.action in GAME_ACTIONS)
out["dup"] = [f"{k}" for k, n in ids.items() if n > 1]
plats = {op.platform for _, ops in planned for op in ops}
planned_ids = set(ids)
out["held_unplanned"] = [f"{p}/{i}" for (p, i), s in rows.items() if p in plats and (p, i) not in planned_ids and all(x.startswith(str(R) + "/Nintendo") or x.startswith(str(R) + "/Sega") for x in s)]
print("actions", dict(acts))
for k, v in out.items():
    print(f"== {k}: {len(v)}")
    for x in v[:60 if k != 'new' else 25]: print("  ", x)
