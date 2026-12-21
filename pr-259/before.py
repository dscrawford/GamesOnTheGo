"""Before (development): the game page on a phone, and the app reopened with the network off."""
import hashlib, sys, tempfile
from pathlib import Path
from harness import world
from playwright.sync_api import sync_playwright
from gotg.catalog import CatalogStore
from gotg.service.app import Config
from gotg.service.artcache import ArtCache
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
ICON = Path("/workspace/viz/web/icons/icon-512.png")
tmp = Path(tempfile.mkdtemp())
rom = bytes(0x8000)
(tmp / "lib").mkdir()
(tmp / "lib" / "usa.offline_demo.gb").write_bytes(rom)
cat = CatalogStore(db=tmp / "c.db", roots=[tmp / "lib"])
cat.upsert("gb", "usa.offline_demo", {"handler": "single_file", "title": "Offline Demo", "files": [
    {"name": "usa.offline_demo.gb", "path": str(tmp / "lib" / "usa.offline_demo.gb"), "size_bytes": len(rom), "mtime": 1,
     "sha256": hashlib.sha256(rom).hexdigest()}]})
(tmp / "art" / "gb").mkdir(parents=True)
(tmp / "art" / "gb" / "usa.offline_demo.png").write_bytes(ICON.read_bytes())
with world(tmp / "w", config=Config(token="client-token"), catalog=cat, art=ArtCache(tmp / "art")) as w, sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(**p.devices["Pixel 7"])
    ctx.add_init_script(f"sessionStorage.setItem('gotg.bearer', {w.token_for('alice')!r})")
    page = ctx.new_page()
    page.goto(f"{w.served.url}/ui/#/game/gb/usa.offline_demo")
    page.wait_for_selector("#play", timeout=15000)
    page.screenshot(path=out / "before-game.png")
    ctx.set_offline(True)
    try:
        page.goto(f"{w.served.url}/ui/")
    except Exception as e:
        print("offline goto:", str(e).splitlines()[0])
    page.wait_for_timeout(1000)
    page.screenshot(path=out / "before-offline.png")
    b.close()
