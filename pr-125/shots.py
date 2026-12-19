"""Screenshot the website's Stream chooser for a mod-only game, from one checkout's mock and static files.

python shots.py <repo> <out-prefix> <before|after>
"""
import sys
from pathlib import Path

repo, prefix, mode = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
sys.path[:0] = [str(repo / "src"), str(repo / "tests" / "web")]
import mock_server as m  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

KEY = "n64/usa.game_00"
m.PORTS[:] = [
    {"output": "n64.usa.game_00.larp", "variant": "larp", "description": "LARP mod.", "build": None},
    {"output": "n64.usa.game_00.vodka", "variant": "vodka", "description": "Vodka mod.", "build": None},
]
# The desktop has built only the two mods. Before, its host folded them into the plain key.
desk = m.V2["desk"]["games"]
desk.clear()
desk.update({KEY} if mode == "before" else {f"{KEY}.larp", f"{KEY}.vodka"})
_games = m.games
m.games = lambda: [{**g, "title": "Grand Theft Auto VI (stand-in)"} if g["id"] == "usa.game_00" else g for g in _games()]

server = m.serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    page = p.chromium.launch().new_page(viewport={"width": 900, "height": 1400})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    page.goto(f"{base}/ui/#/game/n64/usa.game_00")
    page.locator("#stream").click()
    page.locator("#chooser li[data-host=desk] .chip").wait_for()
    page.wait_for_timeout(800)
    page.locator("#chooser").screenshot(path=f"{prefix}-plain.png")
    if mode == "after":
        page.select_option("#mod", "vodka")
        page.wait_for_timeout(300)
        page.locator("#chooser").screenshot(path=f"{prefix}-vodka.png")
        print(page.locator("#chooser li[data-host=desk] a").get_attribute("href"))
server.shutdown()
