"""QA: the real service as API + byte host for a 3-file game with Darner's runtime; writes both scripts and serves."""
import hashlib, json, os, sys
from pathlib import Path
from gotg.catalog import CatalogStore
from gotg.service.app import Config, make_server
from gotg.service.download_script import render
from gotg.runtimes import find
from gotg.tokens import TokenStore

work = Path(sys.argv[1]); lib = work / "lib" / "rel"; lib.mkdir(parents=True, exist_ok=True)
G = ("xboxseries", "world.qa_big_game")
sizes = {"game/levels.rpf": 40 << 20, "game/audio.rpf": 20 << 20, "eboot.bin": 4 << 20}
files = []
for name, size in sizes.items():
    p = lib / name; p.parent.mkdir(parents=True, exist_ok=True)
    if not p.exists(): p.write_bytes(os.urandom(size))
    files.append({"name": name, "path": str(p), "size_bytes": size, "mtime": int(p.stat().st_mtime),
                  "sha256": hashlib.sha256(p.read_bytes()).hexdigest()})
games = work / "env-games" / G[0]; games.mkdir(parents=True, exist_ok=True)
(games / f"{G[1]}.darner.nix").write_text("{ base, ... }: base\n")
here = work / "runtimes" / G[0] / G[1] / "darner"; (here / "files").mkdir(parents=True, exist_ok=True)
rt = {"darner.exe": os.urandom(39 << 20), "Start Darner.cmd": b'@echo off\r\nset "DARNER_UPSCALER_SCALE=performance"\r\ndarner.exe\r\n'}
for n, d in rt.items(): (here / "files" / n).write_bytes(d)
(here / "runtime.json").write_text(json.dumps({"version": 1, "name": "Darner", "script": "Start Darner.cmd",
    "files": [{"name": n, "size": len(d), "sha256": hashlib.sha256(d).hexdigest()} for n, d in sorted(rt.items())]}))
cat = CatalogStore(db=work / "state" / "catalog.db", roots=[work / "lib"])
cat.upsert(*G, {"handler": "xbox_series_dump", "title": "QA Big Game", "files": files})
store = TokenStore(db=work / "state" / "tokens.db")
srv = make_server("127.0.0.1", 18080, Config(token="legacy-qa", files_url="http://127.0.0.1:18080"), catalog=cat,
                  token_store=store, games_dir=games.parent, runtimes_dir=work / "runtimes")
game = cat.entry(*G)
r = find(work / "runtimes", *G, "darner")
common = dict(game=game, api="http://127.0.0.1:18080", hosts=["http://127.0.0.1:18080"],
              page="https://gotg.dcraw.net/ui/#/game/xboxseries/world.qa_big_game", expires="2027-01-07 03:00 UTC")
for variant, runtime in (("", None), ("darner", ("darner", r.name, [{"name": f.name, "size": f.size, "sha256": f.sha256} for f in r.files]))):
    token = store.issue(f"qa-dl-00000{len(variant)}", "qa", 7 * 86400, scope="/".join(G))
    name = f"gotg-download-{G[1]}{'.' + variant if variant else ''}.sh"
    (work / name).write_text(render("sh", token=token, runtime=runtime, **common))
print("ready", flush=True)
srv.serve_forever()
