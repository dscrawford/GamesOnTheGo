"""Screenshot the website's Stream chooser for GTA VI, from one checkout's mock and static files.

python shots3.py <repo> <out.png>
The desk has built plain GTA VI (the website's Install sent no variant), larp and vodka, as the live desktop had.
"""
import sys
from pathlib import Path

repo, out = Path(sys.argv[1]), sys.argv[2]
sys.path[:0] = [str(repo / "src"), str(repo / "tests" / "web")]
import mock_server as m  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

KEY = "xboxseries/world.grand_theft_auto_vi"
desk = m.V2["desk"]
desk["platforms"] = [*desk["platforms"], "xboxseries"]
desk["games"].clear()
desk["games"].update({KEY, f"{KEY}.larp", f"{KEY}.vodka"})
if not hasattr(m, "GTA_PORTS"):
    # Before: master's mock lists no mods for GTA VI; give it the env files' two, as /ports does live.
    _get = m.Handler._route
    import json

    def do_GET(self):
        if self.path.split("?")[0] == f"/ports/{KEY}":
            body = json.dumps({"version": 1, "available": [
                {"output": f"xboxseries.world.grand_theft_auto_vi.{v}", "variant": v, "description": "", "build": None}
                for v in ("larp", "vodka")]}).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return None
        return _get(self)

    m.Handler.do_GET = do_GET

server = m.serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    page = p.chromium.launch().new_page(viewport={"width": 900, "height": 1400})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    page.goto(f"{base}/ui/#/game/{KEY}")
    page.locator("#stream").click()
    page.locator("#chooser li[data-host=desk] .chip").wait_for()
    page.wait_for_timeout(800)
    page.locator("#chooser").screenshot(path=out)
    print(page.locator("#mod").input_value(), [o.inner_text() for o in page.locator("#mod option").all()])
    print(page.locator("#chooser li[data-host=desk] a").get_attribute("href"))
server.shutdown()
