"""Header screenshots of a GOTG checkout's site, as the installed app or a tab, against the mock service."""
import sys
repo, out, app = sys.argv[1], sys.argv[2], sys.argv[3] == "app"
sys.path[:0] = [f"{repo}/tests/web", f"{repo}/src"]
from mock_server import serve
from playwright.sync_api import sync_playwright, expect
STANDALONE = ("const mm = matchMedia.bind(window); window.matchMedia = (q) => q === '(display-mode: standalone)'"
              " ? Object.assign(new EventTarget(), { matches: true, media: q }) : mm(q);")
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch()
    c = b.new_context(viewport={"width": 900, "height": 300}, device_scale_factor=2)
    c.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = c.new_page()
    if app:
        page.add_init_script(STANDALONE)
    page.goto(f"{base}/ui/")
    expect(page.locator(".tile").first).to_be_visible()
    page.wait_for_timeout(500)
    shown = [c for c in ("#install-gotg", "#steam-connect") if page.locator(c).is_visible()]
    page.locator("header").screenshot(path=out)
    print(out, "visible:", shown)
    b.close()
server.shutdown()
