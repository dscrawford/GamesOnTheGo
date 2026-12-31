"""PR visual: the game page's script row with Mods on vodka (plain) and on Darner, from the mock server."""
import sys
from playwright.sync_api import sync_playwright, expect
from mock_server import serve
out = sys.argv[1]
server = serve(); base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch(); c = b.new_context(viewport={"width": 1280, "height": 1100})
    c.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = c.new_page(); page.goto(f"{base}/ui/#/game/xboxseries/world.grand_theft_auto_vi")
    expect(page.locator("#mod")).to_have_value("vodka")
    expect(page.locator("#download-script")).to_be_visible()
    page.locator(".menu").screenshot(path=f"{out}/vodka.png")
    page.select_option("#mod", "darner")
    expect(page.locator("#download-script span")).to_contain_text("Darner")
    with page.expect_download():
        page.locator("#download-script button[data-shell=sh]").click()
    page.locator(".menu").screenshot(path=f"{out}/darner.png")
    b.close()
server.shutdown()
