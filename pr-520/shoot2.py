"""The Linux install section signed in, after the sign-in is made, and signed out: shoot2.py <tree> <out-prefix>."""
import sys
sys.path[:0] = [sys.argv[1] + "/src", sys.argv[1] + "/tests/web"]
from mock_server import serve
from playwright.sync_api import sync_playwright

LINUX = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
out = sys.argv[2]
with sync_playwright() as p:
    b = p.chromium.launch()
    for tag, who in (("in", "admin"), ("out", None)):
        c = b.new_context(user_agent=LINUX, viewport={"width": 1100, "height": 900}, device_scale_factor=1)
        if who:
            c.add_cookies([{"name": "gotg_session", "value": who, "url": base}])
        pg = c.new_page()
        pg.goto(f"{base}/ui/#/install")
        pg.wait_for_selector("#install-linux")
        if who:
            pg.locator("#install-make, #install-copy").first.click()
            pg.wait_for_timeout(800)
        pg.locator("#install-linux").screenshot(path=f"{out}-{tag}.png")
        c.close()
    b.close()
