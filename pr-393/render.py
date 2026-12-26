"""Screenshots of the admin page's invite card and the install page, from a live service of a checkout.

usage: shots.py <repo> <out-prefix> [install]
"""

import sys
import tempfile
import threading
from pathlib import Path

repo, prefix = Path(sys.argv[1]), sys.argv[2]
with_install = len(sys.argv) > 3
sys.path.insert(0, str(repo / "src"))

from playwright.sync_api import sync_playwright  # noqa: E402

from gotg.service.app import Config, make_server  # noqa: E402
from gotg.tokens import TokenStore  # noqa: E402

tmp = Path(tempfile.mkdtemp())
store = TokenStore(db=tmp / "tokens.db")
store.claim(store.mint_invite("daniel-desktop"))
store.claim(store.mint_invite("daniel-deck"))
config = Config(token="legacy", admin_token="ADMIN", index_token="index")
server = make_server("127.0.0.1", 0, config, token_store=store)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_address[1]}"

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1000, "height": 900}, device_scale_factor=1)
    page.goto(base + "/admin/")
    page.fill("#token", "ADMIN")
    page.click("#login-form button")
    page.wait_for_selector("#app:not([hidden])")
    page.fill("#user", "alice")
    if not with_install:
        page.fill("#name", "alice-deck")
    page.click("#invite-form button")
    page.wait_for_selector("#minted:not([hidden])")
    page.screenshot(path=f"{prefix}-admin.png", full_page=True)
    if with_install:
        link = page.input_value("#minted-install-link")
        deck = browser.new_page(viewport={"width": 1280, "height": 800})
        deck.goto(link.replace(link.split("/install")[0], base))
        deck.wait_for_selector("#form:not([hidden])")
        deck.fill("#machine", "deck")
        deck.screenshot(path=f"{prefix}-install.png", full_page=True)
        with deck.expect_download() as dl:
            deck.click("#form > button")
        dl.value.save_as(f"{prefix}-Install GOTG.desktop")
        deck.goto(link.replace(link.split("/install")[0], base).replace("gotgi_", "gotgi_x"))
        deck.reload()
        deck.wait_for_selector("#error:not([hidden])")
        deck.screenshot(path=f"{prefix}-install-bad.png")
    browser.close()
server.shutdown()
