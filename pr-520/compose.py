"""Before/after board for PR 520 from the four screenshots shoot.py made."""
import base64, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
d = Path(sys.argv[1])
img = lambda n: "data:image/png;base64," + base64.b64encode((d / n).read_bytes()).decode()
html = f"""<html><body style="margin:0;background:#0b0b0d;color:#eee;font:16px system-ui;padding:16px">
<h2 style="margin:0 0 4px">PR #520: Install GOTG, before / after (the website at #/install, mock service)</h2>
<p style="margin:0 0 12px;color:#aaa">Before: an "Install" tab (signed-in only) with an install-link button. After: an "Install GOTG" chip, top right on every page; phone leads with the web app, Linux with the one-line installer and the systems it supports.</p>
<div style="display:flex;gap:16px;align-items:flex-start">
<div><h3>Before: Linux desktop</h3><img src="{img('before-linux.png')}" width="560"></div>
<div><h3>After: Linux desktop</h3><img src="{img('after-linux.png')}" width="560"></div>
<div><h3>Before: phone</h3><img src="{img('before-phone.png')}" width="250"></div>
<div><h3>After: phone</h3><img src="{img('after-phone.png')}" width="250"></div>
</div></body></html>"""
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1720, "height": 700})
    pg.set_content(html); pg.screenshot(path=str(d / "install-gotg.png"), full_page=True); b.close()
