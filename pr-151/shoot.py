"""Run the real service from a checkout on a one-game catalog and screenshot Mother 3's page and its player."""

import inspect
import io
import sys
import threading
import zipfile
from pathlib import Path

from playwright.sync_api import sync_playwright

from gotg.catalog import CatalogStore
from gotg.saves import SavesStore
from gotg.service.app import Config, make_server

repo, out, tag = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
tmp = out / f"lib-{tag}"
tmp.mkdir(parents=True, exist_ok=True)
rom = tmp / "jpn.mother_3.zip"
buf = io.BytesIO()
with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr("Mother 3 (Japan).gba", bytes(32 * 1024 * 1024))  # the right size, not the right dump
rom.write_bytes(buf.getvalue())
(out / f"db-{tag}").mkdir(exist_ok=True)
catalog = CatalogStore(db=out / f"db-{tag}" / "c.db", roots=[tmp])
catalog.upsert("gba", "jpn.mother_3", {"handler": "single_file", "title": "Mother 3 (Japan)", "files": [
    {"name": rom.name, "path": str(rom), "size_bytes": rom.stat().st_size, "mtime": 1, "sha256": None}]})
kw = {"files_dir": tmp, "ejs_dir": Path("/workspace/ejs")}
params = inspect.signature(make_server).parameters
if "games_dir" in params:
    kw |= {"games_dir": repo / "src/client/env/games", "play_patches_dir": Path("/workspace/pp")}
server = make_server("127.0.0.1", 0, Config(token="t", web_dir=str(repo / "src/gotg/service/static")), SavesStore(root=out / f"db-{tag}" / "saves"), catalog, **kw)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_port}"

with sync_playwright() as p:
    b = p.chromium.launch()
    page = b.new_page(viewport={"width": 900, "height": 560})
    page.add_init_script("sessionStorage.setItem('gotg.bearer','t'); sessionStorage.setItem('gotg-token','t');")
    page.goto(f"{base}/ui/#/game/gba/jpn.mother_3")
    page.wait_for_selector("#play, #no-play", timeout=15000)
    page.wait_for_timeout(1500)
    page.screenshot(path=out / f"{tag}-page.png")
    if page.locator("#mod").count():
        page.select_option("#mod", "english")
        page.wait_for_selector("#play[href*='variant=english']", timeout=15000)
        page.screenshot(path=out / f"{tag}-page-english.png")
    play = page.locator("#play")
    href = play.get_attribute("href") if play.count() else ""
    print("Mods row:", page.locator("#mod").count() and page.locator("#mod option").all_inner_texts())
    print("Play href:", href)
    if "variant=" in (href or ""):
        page.goto(base + href if href.startswith("/") else href)
        page.wait_for_selector("#error:not([hidden])", timeout=30000)
        print("player says:", page.locator("#error").inner_text())
        page.screenshot(path=out / f"{tag}-player.png")
    b.close()
server.shutdown()
