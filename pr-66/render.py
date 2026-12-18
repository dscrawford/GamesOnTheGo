"""PR #66's before/after: the real page, pressed Play on, through a Cloudflare stand-in, in Firefox.

usage: render.py <before checkout> <after checkout> <out dir>
"""

import subprocess
import sys
import tempfile
from pathlib import Path

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent


def shoot(checkout: str, out: Path, press: bool) -> str:
    with tempfile.TemporaryDirectory() as tmp:
        proc = subprocess.Popen(
            [sys.executable, "-I", str(HERE / "serve.py"), checkout, tmp], stdout=subprocess.PIPE, text=True
        )
        try:
            line = ""
            while not line.startswith("READY "):
                line = proc.stdout.readline()
            _, url, token = line.split()
            with sync_playwright() as p:
                browser = p.firefox.launch()
                page = browser.new_context(
                    viewport={"width": 1100, "height": 300}, extra_http_headers={"Authorization": f"Bearer {token}"}
                ).new_page()
                page.goto(f"{url}/stream/play/cluster")
                page.wait_for_timeout(1500)
                if press and page.is_enabled("#go"):
                    page.click("#go")
                    page.wait_for_function("document.querySelector('#go').hidden === false", timeout=40000)
                    page.wait_for_timeout(500)
                page.screenshot(path=str(out))
                state = f"status={page.inner_text('#status')!r} play_enabled={page.is_enabled('#go')}"
                browser.close()
                return state
        finally:
            proc.kill()


before, after, outdir = sys.argv[1], sys.argv[2], Path(sys.argv[3])
outdir.mkdir(parents=True, exist_ok=True)


def compose(outdir: Path, before_state: str, after_state: str) -> None:
    """Both shots, stacked, each titled with a one-line legend."""
    html = f"""<html><body style="margin:0;padding:16px;background:#fff;font:15px DejaVu Sans,sans-serif;width:1100px">
<h2 style="margin:0 0 4px">Before (master): Play pressed on /stream/play/cluster, no bridge running</h2>
<div style="color:#555;margin-bottom:8px">The relay answers 502; Cloudflare swaps in its HTML page; app.js prints it.</div>
<img src="before.png" style="border:1px solid #999">
<h2 style="margin:20px 0 4px">After (this PR): the same page, the same host with no bridge</h2>
<div style="color:#555;margin-bottom:8px">The page asks <code>reach</code> first: Play stays disabled with the reason.
The relay's 503 + JSON passes Cloudflare.</div>
<img src="after.png" style="border:1px solid #999">
<div style="color:#777;margin-top:10px;font-size:12px">Real service and page from each checkout, in headless Firefox,
behind a stand-in that does what Cloudflare does to an origin 502/504 (serve.py). The host is on 127.0.0.1 here.</div>
</body></html>"""
    (outdir / "compose.html").write_text(html)
    with sync_playwright() as p:
        browser = p.firefox.launch()
        page = browser.new_page(viewport={"width": 1132, "height": 400})
        page.goto((outdir / "compose.html").as_uri())
        page.screenshot(path=str(outdir / "browser-play.png"), full_page=True)
        browser.close()


if __name__ == "__main__":
    b = shoot(before, outdir / "before.png", press=True)
    a = shoot(after, outdir / "after.png", press=True)
    print("before:", b[:120], "\nafter:", a)
    compose(outdir, b, a)
