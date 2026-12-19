"""Serve a checkout's /play/ page with EmulatorJS's real CSS and a stand-in EJS DOM; screenshot and swipe it."""
import http.server, json, sys, threading
from pathlib import Path

repo, ejs_css, out_prefix = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
sys.path.insert(0, str(repo / "src"))
from gotg.service import play_page  # noqa: E402

routes = {"/" + k: v for k, v in play_page.routes().items()}
page_html = routes["/play/"][0].decode().replace(
    '<link rel="stylesheet" href="app.css">', '<link rel="stylesheet" href="ejs.css"><link rel="stylesheet" href="app.css">')
routes["/play/"] = (page_html.encode(), "text/html")
routes["/play/ejs.css"] = (ejs_css.read_bytes(), "text/css")

class H(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        body, ctype = routes.get(self.path.split("?")[0], (b"{}", "application/json"))
        self.send_response(200); self.send_header("Content-Type", ctype); self.end_headers(); self.wfile.write(body)
    def log_message(self, *a): pass

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
threading.Thread(target=srv.serve_forever, daemon=True).start()
url = f"http://127.0.0.1:{srv.server_port}/play/"

FAKE = """
document.body.classList.add('playing');
document.getElementById('error').hidden = true;
const g = document.getElementById('game'); g.classList.add('ejs_parent','ejs_big_screen');
const svg = '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 448 512"><path d="M0 96C0 78 14 64 32 64H416C434 64 448 78 448 96S434 128 416 128H32C14 128 0 114 0 96zM0 256C0 238 14 224 32 224H416C434 224 448 238 448 256S434 288 416 288H32C14 288 0 274 0 256zM416 448H32C14 448 0 434 0 416S14 384 32 384H416C434 384 448 398 448 416S434 448 416 448z"/></svg>';
g.innerHTML = `<div class="ejs_game" style="position:absolute;inset:0;background:linear-gradient(#2a4a7a,#1d2f4f)">
 <div style="color:#fff8;font:700 40px sans-serif;position:absolute;top:40%;width:100%;text-align:center">game canvas</div></div>
 <div class="ejs_virtualGamepad_parent"><div class="ejs_virtualGamepad_left"><div class="ejs_virtualGamepad_button" style="left:37px;top:37px">+</div></div>
 <div class="ejs_virtualGamepad_right"><div class="ejs_virtualGamepad_button" style="left:0;top:40px">B</div><div class="ejs_virtualGamepad_button" style="right:0;top:0">A</div></div>
 <div class="ejs_virtualGamepad_bottom"><div class="ejs_virtualGamepad_button" style="width:56px;height:24px;line-height:24px;font-size:12px;border-radius:12px">SELECT</div></div></div>
 <div class="ejs_menu_bar ejs_menu_bar_hidden" style="position:absolute;left:0;right:0;bottom:0;display:flex;gap:14px;color:#fff;font:15px sans-serif">
   <span>Pause</span><span>Restart</span><span>Save State</span><span>Load State</span><span>Settings</span><span>Fullscreen</span></div>
 <div class="ejs_virtualGamepad_open">${svg}</div>`;
const bar = g.querySelector('.ejs_menu_bar');
window.EJS_emulator = { started: true, menu: {
  open() { bar.classList.remove('ejs_menu_bar_hidden'); },
  close() { bar.classList.add('ejs_menu_bar_hidden'); },
  toggle() { bar.classList.toggle('ejs_menu_bar_hidden'); } } };
"""

from playwright.sync_api import sync_playwright  # noqa: E402

def swipe(page, x, y0, y1):
    """A one-finger swipe as touch events dispatched on whatever is under the start point."""
    page.evaluate("""([x,y0,y1]) => {
      const t = document.elementFromPoint(x,y0);
      const mk = (y) => new Touch({identifier:1, target:t, clientX:x, clientY:y});
      t.dispatchEvent(new TouchEvent('touchstart',{bubbles:true,cancelable:true,touches:[mk(y0)],changedTouches:[mk(y0)]}));
      t.dispatchEvent(new TouchEvent('touchend',{bubbles:true,cancelable:true,touches:[],changedTouches:[mk(y1)]}));
    }""", [x, y0, y1])

def hidden(page):
    return page.evaluate("document.querySelector('.ejs_menu_bar').classList.contains('ejs_menu_bar_hidden')")

with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 844, "height": 390}, device_scale_factor=2, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    page.goto(url); page.wait_for_timeout(300)
    page.evaluate(FAKE); page.wait_for_timeout(500)
    page.screenshot(path=f"{out_prefix}-hidden.png")
    btn = page.evaluate("(() => { const r = document.querySelector('.ejs_virtualGamepad_open').getBoundingClientRect(); return [r.width, r.height, getComputedStyle(document.querySelector('.ejs_virtualGamepad_open')).opacity]; })()")
    res = {"button": btn}
    swipe(page, 420, 380, 300); page.wait_for_timeout(500)
    res["edge_swipe_up_opens"] = not hidden(page)
    page.screenshot(path=f"{out_prefix}-swiped.png")
    swipe(page, 420, 150, 250); page.wait_for_timeout(100)
    res["swipe_down_closes"] = hidden(page)
    swipe(page, 420, 200, 100)
    res["mid_screen_swipe_up_ignored"] = hidden(page)
    page.tap(".ejs_virtualGamepad_open"); r1 = not hidden(page)
    page.tap(".ejs_virtualGamepad_open"); r2 = hidden(page)
    res["tap_opens_then_tap_closes"] = r1 and r2
    print(json.dumps(res))
    b.close()
