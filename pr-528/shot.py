"""Screenshot GTA VI's page from a tree's own mock server, with a given Mods pick."""
import sys
from pathlib import Path
repo, out, pick = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
sys.path[:0] = [str(repo / "src"), str(repo / "tests/web")]
from mock_server import serve
from playwright.sync_api import sync_playwright
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 1100, "height": 900})
    ctx.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = ctx.new_page()
    page.goto(f"{base}/ui/#/game/xboxseries/world.grand_theft_auto_vi")
    page.wait_for_selector("#mod")
    if pick != "-":
        page.select_option("#mod", pick)
    page.wait_for_timeout(400)
    page.locator(".menu").screenshot(path=out)
    b.close()
server.shutdown()
