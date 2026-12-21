"""gotg-smoke deploy against a real gotg-api + gotg-library pair, as the PostSync Job runs it."""
import contextlib, io, os, sys, tempfile
from pathlib import Path
sys.path[:0] = ["/workspace/GamesOnTheGo/src", "/workspace/GamesOnTheGo/tests/service"]
from harness import serve
from gotg import smoke
from gotg.catalog import CatalogStore
from gotg.service.app import Config
from gotg.tokens import TokenStore
REV = sys.argv[1]; PIN = sys.argv[2]
tmp = Path(tempfile.mkdtemp()); root = tmp / "Games"; (root / "n64").mkdir(parents=True)
rom = root / "n64" / "zelda.z64"; rom.write_bytes(b"rom")
cat = CatalogStore(db=tmp / "catalog.db", roots=[root])
cat.upsert("n64", "usa.the_legend_of_zelda", {"handler": "single_file", "title": "Zelda",
           "files": [{"name": "zelda.z64", "path": str(rom), "size_bytes": 3, "mtime": 1}]})
os.environ["GOTG_ADMIN_TOKEN"] = "admin-token"
with serve(Config(token="c", admin_token="admin-token"), token_store=TokenStore(tmp / "t.db"), revision=REV) as api:
    with serve(Config(token="c", auth_url=api.url), None, cat, revision=REV) as lib:
        print(f"$ gotg-smoke deploy --revision {PIN[:12]}…   # gotg-api and gotg-library built from {REV[:12]}…")
        err = io.StringIO()
        with contextlib.redirect_stderr(err):
            code = smoke.main(["deploy", "--api", api.url, "--admin", api.url, "--library", lib.url, "--revision", PIN])
        print(err.getvalue().replace(api.url, "http://gotg-api").rstrip()); print(f"exit {code}")
