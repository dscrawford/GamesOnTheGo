"""Screenshot GTA VI's opened Files table (top and bottom rows) from a tree's mock, with a Mods pick."""
import sys
from pathlib import Path
repo, out, pick = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
sys.path[:0] = [str(repo / "src"), str(repo / "tests/web")]
from mock_server import serve
from playwright.sync_api import sync_playwright
server = serve()
base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 1100, "height": 900})
    ctx.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
    page = ctx.new_page()
    page.goto(f"{base}/ui/#/game/xboxseries/world.grand_theft_auto_vi")
    page.wait_for_selector("#mod")
    if pick != "-":
        page.select_option("#mod", pick)
    page.locator("details.files summary").click()
    # Keep the summary, three game rows and whatever follows the last game row.
    page.evaluate("""() => { const rows = [...document.querySelectorAll('details.files tr')];
      const game = rows.filter(r => !r.classList.contains('runtime') && !r.classList.contains('runtime-head')).slice(1);
      game.slice(3, -1).forEach(r => r.style.display = 'none');
      const gap = document.createElement('tr'); gap.innerHTML = '<td colspan=2 style="color:#888">⋮ (125 more)</td>';
      game[3].before(gap); }""")
    page.wait_for_timeout(300)
    page.locator("details.files").screenshot(path=out)
    b.close()
server.shutdown()
