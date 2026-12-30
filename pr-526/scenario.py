"""Publish two entries through a transport that misses DNS: body_harvest twice, bakugan five times."""
import io, json, logging, socket, sys, tempfile, urllib.error
from pathlib import Path
from gotg.indexer import publish as pub
from gotg.indexer.config import load
from gotg.indexer.rules import defaults
from gotg.indexer.run import run_paths

logging.basicConfig(format="%(levelname)s %(message)s", level=logging.INFO, stream=sys.stdout)
logging.getLogger("gotg-importer").setLevel(logging.ERROR)
miss = lambda: urllib.error.URLError(socket.gaierror(-2, "Name or service not known"))
script = {"/catalog/n64/usa.body_harvest": 2, "/catalog/n64/eur.bakugan_battle_brawlers": 5}

class R:
    def __init__(s, b): s.status, s.b = 200, b
    def __enter__(s): return s
    def __exit__(s, *a): return False
    def read(s): return s.b

class T:
    def open(self, req, timeout):
        if script.get(req.selector, 0) > 0:
            script[req.selector] -= 1
            raise miss()
        return R(b'{"games": []}' if req.get_method() == "GET" else req.data)

pub.NO_REDIRECT_OPENER = T()
kw = {"opener": T(), "sleep": lambda s: None} if hasattr(pub, "RETRY_DELAYS") else {}
pub.CatalogAPI.__init__.__defaults__  # noqa
api = pub.CatalogAPI("http://gotg-library.default.svc", "t", **kw)
if not kw:
    import gotg.indexer.publish as m; m.NO_REDIRECT_OPENER = T()
d = Path(tempfile.mkdtemp())
cfg = load({"GAMES_ROOT": str(d / "Games"), "SOURCE_ROOT": str(d / "T"), "STATE_DIR": str(d / "s")})
roms = cfg.source_root / "Nintendo - Nintendo 64 (BigEndian)"; roms.mkdir(parents=True); cfg.games_root.mkdir()
for n in ["Body Harvest (USA).zip", "Bakugan Battle Brawlers (Europe).zip"]: (roms / n).write_bytes(b"rom")
p = pub.Publisher(api)
stats = run_paths([roms], cfg, defaults(), dry_run=False, publisher=p)
print("published:", ", ".join(sorted(k[1] for k in p.published_this_run)) or "none")
print("summary:", stats.summary())
