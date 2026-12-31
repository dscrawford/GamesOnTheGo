"""This checkout's service over a stand-in GTA VI and the Nix-built runtimes: runtime files alone."""
import hashlib, sys, tempfile, threading, urllib.error, urllib.request
from pathlib import Path
from gotg.catalog import CatalogStore
from gotg.service.app import Config, make_server

repo, runtimes = Path(sys.argv[1]), Path(sys.argv[2])
tmp = Path(tempfile.mkdtemp())
GAME = "world.grand_theft_auto_vi"
(tmp / "lib").mkdir()
(tmp / "lib" / "game_scarlett_master.exe").write_bytes(b"MZ" * 5000)
cat = CatalogStore(db=tmp / "c.db", roots=[tmp / "lib"])
cat.upsert("xboxseries", GAME, {"handler": "xbox_series_dump", "title": "GTA VI", "files": [
    {"name": "game_scarlett_master.exe", "path": str(tmp / "lib/game_scarlett_master.exe"), "size_bytes": 10000, "mtime": 1}]})
srv = make_server("127.0.0.1", 0, Config(token="t"), None, cat, games_dir=repo / "src/client/env/games", runtimes_dir=runtimes)
threading.Thread(target=srv.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{srv.server_port}"

def req(path, headers):
    r = urllib.request.Request(base + path, headers={"Authorization": "Bearer t", **headers})
    try:
        with urllib.request.urlopen(r) as x:
            return x.status, dict(x.headers), x.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read()

g = f"/games/xboxseries/{GAME}"
for path, hdr in [(f"{g}/darner.exe?runtime=darner", {}), (f"{g}/darner.exe?runtime=darner", {"Range": "bytes=41314300-"}),
                  (f"{g}/Start%20Darner.cmd?runtime=darner", {}), (f"{g}/game_scarlett_master.exe", {}),
                  (f"{g}/nope.exe?runtime=darner", {}), (f"{g}/darner.exe?runtime=larp", {})]:
    s, h, body = req(path, hdr)
    print(f"$ GET {path}" + (f"   Range: {hdr['Range']}" if hdr else ""))
    line = f"{s}  Content-Length: {h.get('Content-Length')}"
    if h.get("Content-Range"):
        line += f"  Content-Range: {h['Content-Range']}"
    if s == 200 and "darner.exe" in path:
        line += f"  sha256 {hashlib.sha256(body).hexdigest()[:12]}…  ETag {h.get('ETag', '')[:14]}…"
    print(line)
srv.shutdown()
