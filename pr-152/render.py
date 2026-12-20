"""Before/after of PR 152: the stream page on a phone, 4 s into a stream, after pad keys. Run per checkout."""

import sys
from pathlib import Path

from mock_server import serve
from playwright.sync_api import sync_playwright

out = Path(sys.argv[1])
out.mkdir(parents=True, exist_ok=True)
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    browser = p.chromium.launch()
    phone = browser.new_page(viewport={"width": 844, "height": 390}, has_touch=True, is_mobile=True)
    phone.goto(f"{base}/auth/login?as=admin&next=/ui/")
    phone.route("**/stream/play/laptop/webrtc", lambda route: None)
    phone.goto(f"{base}/stream/play/laptop")
    phone.wait_for_function("!document.getElementById('go').disabled")
    phone.locator("#go").tap()
    phone.wait_for_timeout(4000)
    phone.screenshot(path=out / "4s.png")
    phone.evaluate("() => { window.clicks = 0; for (const b of document.querySelectorAll('#bar button'))"
                   " b.addEventListener('click', () => window.clicks++); }")
    phone.locator("#full").focus()
    for key in ["ArrowLeft", "Enter", " ", "Enter"]:
        phone.keyboard.press(key)
    (out / "clicks.txt").write_text(str(phone.evaluate("window.clicks")))
    (out / "label.txt").write_text(phone.locator("#full").inner_text())
    browser.close()
server.shutdown()
