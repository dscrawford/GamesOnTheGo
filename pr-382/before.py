"""Before/after shots: a game running in /play on a Pixel 7 while the server's revision changes."""
import hashlib, sys, tempfile, time
from pathlib import Path
from gb_rom import game_boy_rom
from harness import world
from playwright.sync_api import sync_playwright
from gotg.catalog import CatalogStore
from gotg.service.app import Config
import os

out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
EJS, WEB = Path(os.environ["GOTG_E2E_EJS"]), Path(os.environ["GOTG_E2E_WEB"])
P, G = "gb", "usa.offline_demo"
tmp = Path(tempfile.mkdtemp()); rom = game_boy_rom()
(tmp / "lib").mkdir(); (tmp / "lib" / f"{G}.gb").write_bytes(rom)
cat = CatalogStore(db=tmp / "c.db", roots=[tmp / "lib"])
cat.upsert(P, G, {"handler": "single_file", "title": "Offline Demo", "files": [{"name": f"{G}.gb", "path": str(tmp / "lib" / f"{G}.gb"), "size_bytes": len(rom), "mtime": 1, "sha256": hashlib.sha256(rom).hexdigest()}]})
with world(tmp / "w", config=Config(token="client-token", web_dir=str(WEB)), catalog=cat, ejs_dir=EJS) as w, sync_playwright() as p:
    b = p.chromium.launch(args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader"])
    ctx = b.new_context(**p.devices["Pixel 7"])
    ctx.add_init_script(f"sessionStorage.getItem('gotg.bearer') || sessionStorage.setItem('gotg.bearer', {w.token_for('alice')!r})")
    page = ctx.new_page()
    page.goto(f"{w.served.url}/play/?platform={P}&id={G}")
    for _ in range(300):
        if page.evaluate("!!(window.EJS_emulator && window.EJS_emulator.started)"): break
        time.sleep(0.2)
    time.sleep(4)
    w.served.server.RequestHandlerClass.revision = "deploy-3"
    ctx.set_offline(True); ctx.set_offline(False)
    time.sleep(8)
    page.screenshot(path=out / "play.png")
    print("revision the server serves:", w.served.call("GET", "/version", token=None)[1].get("X-Gotg-Revision"))
    b.close()
