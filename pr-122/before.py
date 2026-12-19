import sys
from pathlib import Path
from mock_server import serve
from playwright.sync_api import expect, sync_playwright
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
server = serve(); base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch(); page = b.new_page(viewport={"width": 1100, "height": 800})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    expect(page.locator(".tile").first).to_be_visible()
    page.goto(f"{base}/ui/#/game/n64/usa.game_04")
    page.locator("#stream").click()
    expect(page.locator("#chooser li[data-host=desk]")).to_have_attribute("data-state", "install")
    page.wait_for_timeout(500)
    page.screenshot(path=out / "chooser.png")
    page.goto(f"{base}/ui/#/game/n64/usa.game_02")
    expect(page.locator("#stream")).to_be_visible(); page.wait_for_timeout(500)
    page.screenshot(path=out / "detail.png")
    b.close()
server.shutdown()
