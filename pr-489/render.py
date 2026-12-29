"""Before/after of the Admin tab, from each checkout's real files against its mock server."""
import subprocess, sys, time
from pathlib import Path
from playwright.sync_api import sync_playwright

out = Path(sys.argv[1])
shots = []
for label, tree in (("before", "/workspace/viz/before"), ("after", "/workspace/GamesOnTheGo")):
    srv = subprocess.Popen([sys.executable, "-u", "tests/web/mock_server.py", "0"], cwd=tree, env={"PYTHONPATH": "src"},
                           stdout=subprocess.PIPE, text=True)
    url = srv.stdout.readline().split()[0].rsplit("/ui/", 1)[0]
    with sync_playwright() as p:
        b = p.chromium.launch()
        pg = b.new_page(viewport={"width": 1100, "height": 760})
        pg.goto(f"{url}/auth/login?as=admin&next=/ui/")
        pg.goto(f"{url}/ui/#/admin")
        pg.wait_for_selector("#tokens")
        if label == "after":
            pg.fill("#sign-in-add input[name=entry]", "Fatcatburglar1")
            pg.get_by_role("button", name="Allow sign-in").click()
            pg.wait_for_selector("#sign-ins tr[data-entry=fatcatburglar1]")
            pg.fill("#sign-in-add input[name=entry]", "Bempis-linux")
            pg.get_by_role("button", name="Allow sign-in").click()
            pg.wait_for_selector("#sign-ins tr[data-entry=bempis-linux]")
        pg.screenshot(path=out / f"{label}.png")
        b.close()
    srv.terminate()
