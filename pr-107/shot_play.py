"""Screenshot the stream play page from a checkout's mock server: shot_play.py <out.png>."""
import sys
from mock_server import serve
from playwright.sync_api import expect, sync_playwright

server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch()
    page = b.new_page(viewport={"width": 1100, "height": 800})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    page.goto(f"{base}/stream/play/desk?game=n64%2Fusa.game_00")
    expect(page.locator("#go")).to_be_enabled()
    page.screenshot(path=sys.argv[1])
    b.close()
server.shutdown()
