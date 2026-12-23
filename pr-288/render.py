"""Before/after of /stream/play in headless Chromium: the real page, a second page as the WebRTC host.

usage: render.py <development tree> <PR tree> <out.png>
"""
import base64, importlib, json, sys
from pathlib import Path
from playwright.sync_api import sync_playwright

ORIGIN = "http://localhost:8799"
HOST_JS = """
async (offer) => {
  const c = document.createElement('canvas'); c.width = 1280; c.height = 720; const g = c.getContext('2d'); let n = 0;
  setInterval(() => { g.fillStyle = `hsl(${n*2 % 360} 60% 35%)`; g.fillRect(0,0,1280,720); g.fillStyle='#fff'; g.font='140px sans-serif'; g.fillText('GOTG host ' + n++, 120, 400); }, 16);
  const pc = window.pc = new RTCPeerConnection();
  await pc.setRemoteDescription({type:'offer', sdp: offer});
  const t = pc.getTransceivers().find(t => t.receiver.track.kind === 'video');
  t.direction = 'sendonly'; await t.sender.replaceTrack(c.captureStream(60).getVideoTracks()[0]);
  await pc.setLocalDescription(await pc.createAnswer());
  await new Promise(r => { pc.onicegatheringstatechange = () => pc.iceGatheringState === 'complete' && r(); setTimeout(r, 1500); });
  return pc.localDescription.sdp;
}
"""

def page_of(tree):
    sys.path.insert(0, str(Path(tree) / "src"))
    for name in [m for m in sys.modules if m == "gotg" or m.startswith("gotg.")]:
        del sys.modules[name]
    play = importlib.import_module("gotg.service.stream_play_page")
    sys.path.pop(0)
    return play.PAGE, play.POLICY, Path(play.__file__).parent / "static/stream"

def shot(browser, tree, chosen):
    html, policy, static = page_of(tree)
    ctx = browser.new_context(viewport={"width": 800, "height": 450})
    host = ctx.new_page()
    def handle(route, _request=None):
        req = route.request
        path = req.url[len(ORIGIN):].split("?")[0]
        if path == "/blank": return route.fulfill(body="<html></html>", content_type="text/html")
        if path == "/stream/play/desk": return route.fulfill(body=html, content_type="text/html", headers={"Content-Security-Policy": policy})
        if path == "/stream/play/desk/reach": return route.fulfill(body=json.dumps({"reachable": True, "udp": "", "error": ""}), content_type="application/json")
        if path == "/stream/play/desk/webrtc" and req.method == "POST":
            return route.fulfill(status=201, body=host.evaluate(HOST_JS, req.post_data), content_type="application/sdp", headers={"Location": "webrtc/1"})
        name = path.rsplit("/", 1)[1]
        if path.startswith("/stream/play/-/") and (static / name).is_file():
            return route.fulfill(body=(static / name).read_bytes(), content_type="text/css" if name.endswith(".css") else "text/javascript")
        return route.fulfill(status=404, body="")
    ctx.route(ORIGIN + "/**", handle)
    host.goto(ORIGIN + "/blank")
    page = ctx.new_page()
    if chosen: page.add_init_script(f"localStorage.setItem('gotg.stream.decode', '{chosen}')")
    page.goto(ORIGIN + "/stream/play/desk"); page.wait_for_timeout(1200)
    page.click("#go"); page.wait_for_timeout(8000)
    page.mouse.move(400, 300); page.wait_for_timeout(500)
    said = page.evaluate("({stats: document.getElementById('stats')?.textContent ?? null, canvas: !!document.getElementById('picture')})")
    png = page.screenshot()
    ctx.close()
    return png, said

before_tree, after_tree, out = sys.argv[1:4]
with sync_playwright() as p:
    b = p.chromium.launch(args=["--autoplay-policy=no-user-gesture-required"])
    panels = [
        ("Before: development", "The browser's WebRTC pipeline decodes; the bar says nothing about it.", *shot(b, before_tree, None)),
        ("After: Decoder: GOTG (default)", "decode-worker.js decodes on a VideoDecoder and draws to its canvas.", *shot(b, after_tree, "page")),
        ("After: Decoder: browser", "The fallback and the button's other setting: the browser decodes, with the same stats line.", *shot(b, after_tree, "browser")),
    ]
    cells = "".join(
        f"<figure><h2>{t}</h2><img src='data:image/png;base64,{base64.b64encode(png).decode()}'>"
        f"<figcaption>{legend}<br><code>stats line: {json.dumps(said['stats'])} &middot; page's own canvas: {'yes' if said['canvas'] else 'no'}</code></figcaption></figure>"
        for t, legend, png, said in panels)
    page = b.new_page(viewport={"width": 2520, "height": 640})
    page.set_content(f"<style>body{{margin:0;padding:16px;background:#16181c;color:#e6e8eb;font:16px system-ui}}h1{{font-size:22px;margin:0 0 12px}}"
        "div{display:flex;gap:16px}figure{margin:0;width:816px}h2{font-size:18px;margin:0 0 6px}img{width:800px;border:1px solid #444}"
        "figcaption{margin-top:6px;line-height:1.5}code{color:#9fd08c;font-size:13px}</style>"
        f"<h1>PR #288: /stream/play decodes the video in the page. Real page in headless Chromium, a fake WebRTC host (software VP8, no GPU).</h1><div>{cells}</div>")
    page.locator("body").screenshot(path=out)
    b.close()
