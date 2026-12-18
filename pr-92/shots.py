"""Before/after of /play/ on a touch screen with a pad connected: real app.js, app.css and EmulatorJS 4.2.3."""
import json, sys, threading
from pathlib import Path

repo, ejs, out, tag = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3]), sys.argv[4]
sys.path[:0] = [str(repo / "src")]
from gotg.service.app import Config, make_server  # noqa: E402
from playwright.sync_api import sync_playwright  # noqa: E402

prg = bytearray([0xEA] * 0x4000)
prg[0:3] = bytes([0x4C, 0x00, 0xC0])  # JMP $C000
prg[0x3FFA:] = bytes([0x00, 0xC0] * 3)
ROM = b"NES\x1a\x01\x01\x00\x00" + bytes(8) + bytes(prg) + bytes(0x2000)

server = make_server("127.0.0.1", 0, Config(token="t" * 32), ejs_dir=ejs)
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_port}"
GAME = {"platform": "nes", "id": "usa.homebrew", "files": [{"name": "homebrew.nes", "size_bytes": len(ROM)}]}

FAKE_PADS = """
window.__pads = [];
navigator.getGamepads = () => window.__pads;
window.__plug = (on) => {
  const pad = { id: "Xbox Wireless Controller", index: 0, connected: on, mapping: "standard", timestamp: 0,
                buttons: Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 })),
                axes: [0, 0, 0, 0] };
  window.__pads = on ? [pad] : [null];
  const e = new Event(on ? "gamepadconnected" : "gamepaddisconnected");
  e.gamepad = pad;
  window.dispatchEvent(e);
};
"""

def fulfil(route):
    url = route.request.url
    if "/play/plan/" in url:
        from gotg.service import play_page
        return route.fulfill(json=play_page.play_plan("nes", "usa.homebrew"))
    if url.endswith("/catalog"):
        return route.fulfill(json={"games": [GAME]})
    if "/saves/" in url:
        return route.fulfill(status=404, body="")
    if "/games/" in url:
        return route.fulfill(body=ROM, headers={"Content-Type": "application/octet-stream"})
    return route.continue_()

errors = []
with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_context(viewport={"width": 844, "height": 390}, has_touch=True, is_mobile=True,
                               device_scale_factor=2).new_page()
    page.on("pageerror", lambda e: errors.append(str(e)))
    page.add_init_script(FAKE_PADS)
    page.route("**/*", fulfil)
    page.goto(f"{base}/play/?platform=nes&id=usa.homebrew")
    page.wait_for_function("document.body.classList.contains('playing')", timeout=60000)
    page.wait_for_timeout(1500)
    vg = page.locator(".ejs_virtualGamepad_parent")
    state = {"no_pad": vg.is_visible()}
    page.screenshot(path=out / f"{tag}-no-pad.png")
    page.evaluate("window.__plug(true)")
    page.wait_for_timeout(500)
    state["pad"] = vg.is_visible()
    page.screenshot(path=out / f"{tag}-pad.png")
    page.evaluate("window.__plug(false)")
    page.wait_for_timeout(500)
    state["pad_gone"] = vg.is_visible()
    page.screenshot(path=out / f"{tag}-pad-gone.png")
    browser.close()
print(tag, json.dumps(state), "errors:", errors)
server.shutdown()
