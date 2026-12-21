"""A phone with no pad, mid-stream, on one checkout: shoot.py <repo> <out.png> [hold]"""
import sys
from pathlib import Path

repo, out, hold = Path(sys.argv[1]), sys.argv[2], len(sys.argv) > 3
sys.path[:0] = [str(repo / "src"), str(repo / "tests/web")]
from mock_server import serve  # noqa: E402
from playwright.sync_api import expect, sync_playwright  # noqa: E402

server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 844, "height": 390}, has_touch=True, is_mobile=True)
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    page.route("**/stream/play/laptop/webrtc", lambda route: None)
    page.goto(f"{base}/stream/play/laptop")
    expect(page.locator("#go")).to_be_enabled()
    page.locator("#go").tap()
    expect(page.locator("#status")).to_have_text("Connecting…")
    if hold:
        cdp = page.context.new_cdp_session(page)
        def centre(sel):
            b = page.locator(sel).bounding_box()
            return b["x"] + b["width"] / 2, b["y"] + b["height"] / 2, b["width"] / 2
        sx, sy, sr = centre("#touchpad .stick")
        ax, ay, _ = centre("#touchpad .a")
        pts = [{"x": sx, "y": sy, "id": 1}, {"x": ax, "y": ay, "id": 2}]
        cdp.send("Input.dispatchTouchEvent", {"type": "touchStart", "touchPoints": pts})
        pts[0] = {"x": sx + sr, "y": sy - sr, "id": 1}
        cdp.send("Input.dispatchTouchEvent", {"type": "touchMove", "touchPoints": pts})
    page.wait_for_timeout(500)  # the bar shows for a while after Play; this is the moment it is up
    page.screenshot(path=out)
    browser.close()
server.shutdown()
