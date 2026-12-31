"""Screenshots of /play/ against the mock service, one per system; argv: repo, out dir, systems..."""
import hashlib, sys
from pathlib import Path
repo, out = Path(sys.argv[1]), Path(sys.argv[2])
sys.path[:0] = [str(repo / "tests/web"), str(repo / "src")]
from gb_rom import game_boy_rom
from mock_server import serve
from playwright.sync_api import sync_playwright

ROM = game_boy_rom()
EXT = {"nes": ".nes", "snes": ".sfc", "gb": ".gb", "gba": ".gba", "genesis": ".md", "n64": ".z64", "psx": ".cue", "nds": ".nds"}
LOADER = """window.GotgSawControls = window.EJS_defaultControls || null;
const g = document.getElementById('game'); g.style.background = '#000'; g.style.display = 'grid'; g.style.placeItems = 'center';
g.innerHTML = '<span style="color:#555;font:20px system-ui">(the game: EmulatorJS draws here)</span>';"""
server = serve(); base = f"http://127.0.0.1:{server.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch()
    for platform in sys.argv[3:]:
        game = {"id": "usa.keys_demo", "platform": platform, "handler": "x", "title": "Keys demo",
                "files": [{"name": "demo" + EXT[platform], "size_bytes": len(ROM), "sha256": hashlib.sha256(ROM).hexdigest()}]}
        c = b.new_context(viewport={"width": 1100, "height": 1250})
        c.add_cookies([{"name": "gotg_session", "value": "admin", "url": base}])
        page = c.new_page()
        cat = {"version": 2, "games": [game]}
        page.route("**/catalog", lambda r: r.fulfill(json=cat))
        page.route("**/games/**", lambda r: r.fulfill(body=ROM, content_type="application/octet-stream"))
        page.route("**/play/ejs/data/loader.js", lambda r: r.fulfill(body=LOADER, content_type="text/javascript"))
        page.goto(f"{base}/play/?platform={platform}&id=usa.keys_demo")
        page.on("console", lambda m: print("console:", m.text))
        try:
            page.wait_for_function("window.GotgSawControls !== undefined", timeout=8000)
        except Exception:
            print(platform, page.evaluate("[document.getElementById('status').textContent, document.getElementById('error').textContent]"))
        page.wait_for_timeout(300)
        page.screenshot(path=str(out / f"{platform}.png"), full_page=True)
        if page.locator("#keys").is_visible():
            page.locator("#keys").screenshot(path=str(out / f"{platform}-keys.png"))
        c.close()
    b.close()
server.shutdown()
