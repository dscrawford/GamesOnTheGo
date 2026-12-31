"""PUT path the publisher sends for the real Bakugan case, with one checkout's indexer."""
import os, sys, tempfile
sys.path.insert(0, sys.argv[1])
from pathlib import Path
from gotg.indexer.execute import STATUS_NOOP, Result
from gotg.indexer.plan import ACTION_HARDLINK, Op
from gotg.indexer.publish import Publisher
t = Path(tempfile.mkdtemp())
name = "Bakugan - Battle Brawlers (Europe) (En,Fr,De,Es,It,Nl,Sv) (B6RP).zip"
src = t / "data/Torrents/Nintendo - Nintendo DS (Decrypted)" / name; src.parent.mkdir(parents=True); src.write_bytes(b"nds")
link = t / "data/Games/nds/eur.bakugan_battle_brawlers.zip"; link.parent.mkdir(parents=True); os.link(src, link)
stored = {"platform": "nds", "id": "eur.bakugan_battle_brawlers", "handler": "single_file", "title": "Bakugan",
          "files": [{"name": link.name, "path": str(link), "size_bytes": 3, "mtime": 0, "sha256": "a" * 64}]}
class API:
    def full_view(self): return {"games": [stored]}
    def put(self, p, i, payload):
        paths = {f["path"] for f in payload["files"]}
        ok = paths == {str(link)}
        short = lambda s: s.replace(str(t), "")
        print(f"stored : {short(str(link))}")
        print(f"PUT    : {short(next(iter(paths)))}")
        print(f"catalog: {'200 (same path)' if ok else '409 entry exists with different paths'}")
op = Op(ACTION_HARDLINK, "nds", str(src), str(link), "eur.bakugan_battle_brawlers", title="Bakugan", handler="no_intro_set")
Publisher(API(), allow_unhashed=True).publish(Result(op, STATUS_NOOP), checksum=False)
