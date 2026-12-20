"""The web chooser while it waits: hosts held back, then reaches held back. argv: <repo> <out prefix>"""
import sys
repo, prefix = sys.argv[1], sys.argv[2]
sys.path[:0] = [f"{repo}/src", f"{repo}/tests/web"]
from mock_server import serve
from playwright.sync_api import sync_playwright

server = serve()
base = f"http://127.0.0.1:{server.server_port}"
held = []
with sync_playwright() as p:
    b = p.chromium.launch()
    page = b.new_page(viewport={"width": 900, "height": 620})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    page.locator(".tile").first.wait_for()
    page.goto(f"{base}/ui/#/game/n64/usa.game_00")
    page.locator("#stream").wait_for()
    page.route("**/stream/hosts?game=*", lambda route: held.append(route))
    page.route("**/reach", lambda route: held.append(route))
    page.locator("#stream").click()
    page.locator("#chooser").wait_for()
    page.wait_for_timeout(300)
    page.locator("#chooser").scroll_into_view_if_needed()
    page.screenshot(path=f"{prefix}-asking.png", clip={"x": 0, "y": 0, "width": 900, "height": 620})
    for r in held[:]:
        if "/stream/hosts" in r.request.url:
            held.remove(r); r.continue_()
    page.locator("#chooser li[data-host]").first.wait_for()
    page.wait_for_timeout(300)
    page.screenshot(path=f"{prefix}-reach.png", clip={"x": 0, "y": 0, "width": 900, "height": 620})
    for r in held: r.continue_()
    b.close()
