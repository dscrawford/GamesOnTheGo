"""PR #490 before/after: the Install tab (mock service) and real public-listener responses."""
import html, json, subprocess, sys
from pathlib import Path
from playwright.sync_api import sync_playwright

out = Path(sys.argv[1])
trees = {"before": "/workspace/viz/before", "after": "/workspace/GamesOnTheGo"}
with sync_playwright() as p:
    b = p.chromium.launch()
    for label, tree in trees.items():
        srv = subprocess.Popen([sys.executable, "-u", "tests/web/mock_server.py", "0"], cwd=tree,
                               env={"PYTHONPATH": "src"}, stdout=subprocess.PIPE, text=True)
        url = srv.stdout.readline().split()[0].rsplit("/ui/", 1)[0]
        pg = b.new_page(viewport={"width": 1000, "height": 560})
        pg.goto(f"{url}/auth/login?as=user&next=/ui/")
        pg.goto(f"{url}/ui/#/install")
        pg.wait_for_timeout(1200)
        if label == "after":
            pg.get_by_role("button", name="Make an install link").click()
            pg.wait_for_selector("#install-url")
        pg.screenshot(path=out / f"ui-{label}.png")
        pg.close()
        srv.terminate()
        rows = json.load(open(out / f"req-{label}.json"))
        cells = "".join(
            f"<tr><td>{html.escape(a)}</td><td><code>{html.escape(r)}</code></td>"
            f"<td class={'ok' if s < 400 else 'bad'}>{s}</td><td>{html.escape(x)}</td></tr>" for a, r, s, x in rows)
        page = (f"<body style='background:#111;color:#ddd;font:15px DejaVu Sans;margin:16px'>"
                f"<style>td{{padding:6px 10px;border-bottom:1px solid #333}}.ok{{color:#6c6}}.bad{{color:#e66}}code{{color:#adf}}</style>"
                f"<div style='color:#999;margin-bottom:6px'>Public listener (dcraw.net/games), signed in as an admin session</div>"
                f"<table>{cells}</table></body>")
        pg = b.new_page(viewport={"width": 1000, "height": 260})
        pg.set_content(page)
        pg.screenshot(path=out / f"req-{label}.png")
        pg.close()
    b.close()
