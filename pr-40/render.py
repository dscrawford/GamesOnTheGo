"""Before/after of the Stream tab: master's SPA vs the PR's, both against the PR's mock /stream/hosts."""
import subprocess, sys
from pathlib import Path
from playwright.sync_api import sync_playwright

pr, master, out = map(Path, sys.argv[1:4])
SHOT = """
import sys; sys.path.insert(0, %r)
from mock_server import serve
from playwright.sync_api import sync_playwright
s = serve(); base = f"http://127.0.0.1:{s.server_port}"
with sync_playwright() as p:
    b = p.chromium.launch(); pg = b.new_page(viewport={"width": 1100, "height": 560})
    pg.goto(f"{base}/auth/login?as=admin&next=/ui/%%23/stream"); pg.wait_for_timeout(1200)
    pg.add_style_tag(content="body::before{content:%r;display:block;padding:.5rem 1rem;background:#2b3240;font-weight:700}")
    pg.screenshot(path=%r); b.close()
"""
for src, title, name in [(master, "Before (master): no Stream tab; #/stream falls back to Games", "before.png"),
                         (pr, "After (PR #40): Stream tab: your hosts + shared, Moonlight and browser links", "after.png")]:
    code = SHOT % (str(pr / "tests/web"), title, str(out / name))
    subprocess.run([sys.executable, "-c", code], env={"PYTHONPATH": str(src / "src"), **__import__("os").environ}, check=True)
