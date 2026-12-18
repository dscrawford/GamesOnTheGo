import sys
from pathlib import Path
sys.path.insert(0, "tests/web")
from mock_server import serve
from playwright.sync_api import expect, sync_playwright

out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
server = serve(); base = f"http://127.0.0.1:{server.server_port}"
errors = []
with sync_playwright() as p:
    b = p.chromium.launch()
    page = b.new_page(viewport={"width": 1100, "height": 860})
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.goto(f"{base}/auth/login?as=admin&next=/ui/%23/game/n64/usa.game_00")
    expect(page.locator("#stream")).to_be_visible()
    page.screenshot(path=out / "1-game.png")
    page.locator("#stream").click()
    expect(page.locator("#chooser li[data-state=ready]")).to_have_count(1)
    expect(page.locator("#chooser li[data-host]")).to_have_count(5)
    page.screenshot(path=out / "2-chooser.png", full_page=True)
    page.locator("#chooser a.machine").click()
    page.wait_for_url("**/stream/play/desk?game=*")
    expect(page.locator("#go")).to_be_enabled()
    page.screenshot(path=out / "3-play-ready.png")
    page.locator("#go").click()
    page.wait_for_timeout(2500)
    page.screenshot(path=out / "4-play-after.png")
    print("status:", page.locator("#status").text_content())
    page.goto(f"{base}/stream/play/htpc?game=n64/usa.game_00")
    page.wait_for_timeout(1000)
    print("htpc:", page.locator("#status").text_content())
    page.goto(f"{base}/stream/play/htpc")
    page.wait_for_timeout(1000)
    print("htpc picker:", page.locator("#status").text_content(), page.locator("#go").is_enabled())
    b.close()
print("errors:", errors)
