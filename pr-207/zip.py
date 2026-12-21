"""Zip a 300-file game from the service (src at argv[1]) while it may hold only 64 fds."""
import os, resource, subprocess, sys, tempfile, time, urllib.request
from pathlib import Path
src = sys.argv[1]
sys.path.insert(0, src)
from gotg.catalog import CatalogStore
tmp = Path(tempfile.mkdtemp())
root = tmp / "Torrents"
files = {f"disc/{i:03d}.bin": f"member {i}".encode() * (i + 1) for i in range(300)}
for n, d in files.items():
    (root / "release" / n).parent.mkdir(parents=True, exist_ok=True); (root / "release" / n).write_bytes(d)
db = tmp / "state" / "catalog.db"
CatalogStore(db=db, roots=[root]).upsert("xboxseries", "world.big_game", {"handler": "xbox_series_dump", "title": "Many Files",
    "files": [{"name": n, "path": str(root / "release" / n), "size_bytes": len(d), "mtime": 1700000000} for n, d in files.items()]})
port = 18431
env = {"PATH": os.environ["PATH"], "PYTHONPATH": src, "HOME": str(tmp), "PORT": str(port), "GOTG_PROXY_TOKEN": "t",
       "GOTG_CATALOG_DB": str(db), "GOTG_LIBRARY_ROOTS": str(root)}
lim = lambda: resource.setrlimit(resource.RLIMIT_NOFILE, (64, 64))
p = subprocess.Popen([sys.executable, "-c", "import sys; from gotg.service.cli import main; sys.exit(main())"], env=env, cwd=tmp,
                     preexec_fn=lim, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
for _ in range(100):
    try: urllib.request.urlopen(f"http://127.0.0.1:{port}/healthz"); break
    except Exception: time.sleep(0.1)
req = urllib.request.Request(f"http://127.0.0.1:{port}/games/xboxseries/world.big_game", headers={"Authorization": "Bearer t"})
print("$ ulimit -n 64; curl -H 'Authorization: Bearer …' /games/xboxseries/world.big_game   # 300 files")
try:
    with urllib.request.urlopen(req) as r: body = r.read(); print(f"HTTP {r.status}  {len(body):,} bytes  ({r.headers['Content-Type']})")
except urllib.error.HTTPError as e: print(f"HTTP {e.code}  {e.read().decode()[:90]}")
p.terminate()
