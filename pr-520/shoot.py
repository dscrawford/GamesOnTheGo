"""Screenshots of the website's install entry, from one tree: shoot.py <tree> <out-prefix>."""
import sys
sys.path[:0] = [sys.argv[1] + "/src", sys.argv[1] + "/tests/web"]
from mock_server import serve
from playwright.sync_api import sync_playwright

PIXEL = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36"
LINUX = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 Chrome/131.0 Safari/537.36"
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
out = sys.argv[2]
with sync_playwright() as p:
    b = p.chromium.launch()
    for tag, ua, vp, mobile in (("linux", LINUX, (1280, 760), False), ("phone", PIXEL, (412, 860), True)):
        c = b.new_context(user_agent=ua, viewport={"width": vp[0], "height": vp[1]}, is_mobile=mobile, device_scale_factor=1)
        c.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
        pg = c.new_page()
        pg.goto(f"{base}/ui/#/install")
        pg.wait_for_timeout(1500)
        pg.screenshot(path=f"{out}-{tag}.png")
        c.close()
    b.close()
