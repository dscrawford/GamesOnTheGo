"""Screenshot the website's Games page from the mock server of a checkout: render_web.py <out.png>."""

import sys

from mock_server import serve
from playwright.sync_api import expect, sync_playwright

out = sys.argv[1]
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1100, "height": 560})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    expect(page.locator(".tile").first).to_be_visible()
    page.wait_for_timeout(800)
    page.screenshot(path=out)
    print(out, page.locator(".tile").first.get_attribute("aria-label"))
    browser.close()
server.shutdown()
