"""This checkout's service over a stand-in GTA VI dump and the Nix-built runtimes: list both zips."""
import io, json, sys, tempfile, threading, urllib.request, zipfile
from pathlib import Path
from gotg.catalog import CatalogStore
from gotg.service.app import Config, make_server

repo, runtimes = Path(sys.argv[1]), Path(sys.argv[2])
tmp = Path(tempfile.mkdtemp())
GAME = "world.grand_theft_auto_vi"
files = {"game_scarlett_master.exe": b"MZ" * 5000, "game/levels.rpf": b"\0" * 100000, "MicrosoftGame.config": b"<Game/>"}
for n, d in files.items():
    (tmp / "lib" / n).parent.mkdir(parents=True, exist_ok=True)
    (tmp / "lib" / n).write_bytes(d)
cat = CatalogStore(db=tmp / "c.db", roots=[tmp / "lib"])
cat.upsert("xboxseries", GAME, {"handler": "xbox_series_dump", "title": "Grand Theft Auto VI",
    "files": [{"name": n, "path": str(tmp / "lib" / n), "size_bytes": len(d), "mtime": 1700000000} for n, d in files.items()]})
srv = make_server("127.0.0.1", 0, Config(token="t"), None, cat, games_dir=repo / "src/client/env/games", runtimes_dir=runtimes)
threading.Thread(target=srv.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{srv.server_port}"

def get(path):
    req = urllib.request.Request(base + path, headers={"Authorization": "Bearer t"})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read()

print("$ GET /ports/xboxseries/" + GAME + "  -> runtimes")
print(json.dumps(json.loads(get(f"/ports/xboxseries/{GAME}")[2])["runtimes"], indent=1))
for q in ("", "?variant=darner", "?variant=larp", "?variant=nope"):
    s, h, body = get(f"/games/xboxseries/{GAME}{q}")
    print(f"\n$ GET /games/xboxseries/{GAME}{q}\n{s}  Content-Length: {h.get('Content-Length')}  body: {len(body)}  {h.get('Content-Disposition', '')}")
    if s == 200:
        z = zipfile.ZipFile(io.BytesIO(body)); assert z.testzip() is None
        for i in z.infolist():
            print(f"  {i.file_size:>10}  {i.filename}")
        if "variant=darner" in q:
            print("\n" + z.read(f"{GAME}/Start Darner.cmd").decode().replace("\r\n", "\n"))
    else:
        print("  " + body.decode()[:120])
srv.shutdown()
