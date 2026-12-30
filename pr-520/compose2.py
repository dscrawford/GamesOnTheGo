"""Before/after board for the signed-in install line, from shoot2.py's four shots: compose2.py <dir>."""
import base64, sys
from pathlib import Path
from playwright.sync_api import sync_playwright
d = Path(sys.argv[1])
img = lambda n: "data:image/png;base64," + base64.b64encode((d / n).read_bytes()).decode()
col = lambda t, n: f'<div><h3 style="margin:6px 0">{t}</h3><img src="{img(n)}" width="620" style="border:1px solid #333"></div>'
html = f"""<html><body style="margin:0;background:#0b0b0d;color:#eee;font:16px system-ui;padding:16px">
<h2 style="margin:0 0 4px">PR #520: the install line signs the machine in (Install GOTG, Linux section, mock service)</h2>
<p style="margin:0 0 12px;color:#aaa">Signed in, after pressing the button. Before: a plain line that asks for a token, with the signed-in line behind "Make an install link". After: the main line is yours; Copy mints a one-time sign-in and the machine joins as you-&lt;name&gt;.</p>
<div style="display:grid;grid-template-columns:auto auto;gap:12px 20px;align-items:start">
{col("Before: signed in", "tok-before-in.png")}{col("After: signed in", "tok-after-in.png")}
{col("Before: signed out", "tok-before-out.png")}{col("After: signed out", "tok-after-out.png")}
</div></body></html>"""
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1320, "height": 700})
    pg.set_content(html); pg.screenshot(path=str(d / "install-line-signed-in.png"), full_page=True); b.close()
