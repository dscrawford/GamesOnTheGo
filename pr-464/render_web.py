"""Before/after of the website: search "zelda", then the game's page. Against tests/web/mock_server.py's catalog
(usa/eur/jpn Zelda as the service labels them), served with a checkout's static files.
PYTHONPATH=<repo>/src:<branch>/tests/web python render.py <out.png> <title>"""
import sys
from mock_server import serve
from playwright.sync_api import sync_playwright
from PIL import Image, ImageDraw, ImageFont
import threading, tempfile, os

out, title = sys.argv[1], sys.argv[2]
server = serve()
threading.Thread(target=server.serve_forever, daemon=True).start()
base = f"http://127.0.0.1:{server.server_port}"
tmp = tempfile.mkdtemp()
with sync_playwright() as p:
    page = p.chromium.launch().new_page(viewport={"width": 900, "height": 560})
    page.goto(f"{base}/auth/login?as=admin&next=/ui/")
    page.locator(".tile").first.wait_for()
    page.fill("input[aria-label=search]", "zelda")
    page.wait_for_timeout(400)
    count = page.locator("#count").inner_text()
    page.screenshot(path=f"{tmp}/a.png")
    page.goto(f"{base}/ui/#/game/n64/usa.zelda")
    page.locator("h1").wait_for()
    page.wait_for_timeout(600)
    page.screenshot(path=f"{tmp}/b.png")
server.shutdown()
a, b = Image.open(f"{tmp}/a.png"), Image.open(f"{tmp}/b.png")
font = ImageFont.truetype(os.environ["FONT"], 28)
small = ImageFont.truetype(os.environ["FONT"], 20)
img = Image.new("RGB", (a.width, 50 + a.height + b.height), (18, 18, 24))
d = ImageDraw.Draw(img)
d.text((16, 10), f"{title} — search \"zelda\": {count}", fill=(255, 255, 255), font=font)
img.paste(a, (0, 50)); img.paste(b, (0, 50 + a.height))
img.save(out)
