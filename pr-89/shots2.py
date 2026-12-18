"""PR: the chooser with the cluster's 'installs first' row, and the play page's cover while it builds."""
import json, sys, time
from pathlib import Path
sys.path.insert(0, "tests/web")
from mock_server import serve
from playwright.sync_api import expect, sync_playwright

out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
server = serve(); base = f"http://127.0.0.1:{server.server_port}"
errors = []
with sync_playwright() as p:
    b = p.chromium.launch()
    page = b.new_page(viewport={"width": 1100, "height": 1000})
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.goto(f"{base}/auth/login?as=admin&next=/ui/%23/game/n64/usa.game_00")
    page.locator("#stream").click()
    expect(page.locator("#chooser li[data-host=cluster] a.machine")).to_be_visible()
    page.locator("#chooser").screenshot(path=out / "chooser.png")
    print("rows:", page.locator("#chooser li[data-host]").evaluate_all("els => els.map(e => e.dataset.host + ':' + e.dataset.state + ':' + e.innerText.replace(/\\n/g,' | '))"))
    # The host claims; its first play builds. The bridge's answer never comes here, as while Wolf starts.
    page.route("**/stream/play/cluster/webrtc", lambda route: None)
    page.route("**/stream/requests/*", lambda route: route.fulfill(status=200, content_type="application/json",
        body=json.dumps({"id": "0123456789abcdef", "state": "claimed", "reason": "", "game": "n64/usa.game_00"}))
        if route.request.method == "GET" else route.continue_())
    page.locator("#chooser li[data-host=cluster] a.machine").click()
    expect(page.locator("#go")).to_be_enabled(timeout=10000)
    page.locator("#go").click()
    expect(page.locator("#cover")).to_have_text("cluster is building the game first; about a minute", timeout=10000)
    page.screenshot(path=out / "play-building.png")
    print("url:", page.url, "| cover:", page.locator("#cover").inner_text(), "| status:", page.locator("#status").inner_text())
    b.close()
print("errors:", errors)
