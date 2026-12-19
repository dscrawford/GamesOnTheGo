"""Before/after of the detail page for a 130-file game: render.py <master checkout> <pr checkout> <outdir>.

Both run the PR branch's mock catalog (it adds the GTA VI-shaped game) against each checkout's static UI.
"""
import base64, importlib.util, subprocess, sys
from pathlib import Path

master, pr, out = (Path(a) for a in sys.argv[1:4])
sys.path[:0] = [str(pr / "src"), str(pr / "tests/web")]
import mock_server  # PR branch mock: has the 130-file game
from playwright.sync_api import sync_playwright

GAME = "#/game/xboxseries/world.grand_theft_auto_vi"


def shoot(static_dir, name, expand=False):
    import functools
    import gotg.service.routes_static as rs
    mock_server.static_file = functools.partial(rs.static_file, root=static_dir)  # that checkout's UI
    server = mock_server.serve()
    base = f"http://127.0.0.1:{server.server_port}"
    with sync_playwright() as p:
        b = p.chromium.launch()
        page = b.new_page(viewport={"width": 1000, "height": 760})
        page.goto(f"{base}/auth/login?as=admin&next=/ui/")
        page.goto(f"{base}/ui/{GAME}")
        page.wait_for_selector("h1")
        page.wait_for_timeout(400)
        if expand:
            page.locator("details.files summary").click()
            page.wait_for_timeout(200)
        buttons = page.locator("button", has_text="Download").count()
        files = mock_server.games()[-1]["files"]
        page.screenshot(path=out / f"{name}.png")
        full_h = page.evaluate("document.documentElement.scrollHeight")
        b.close()
    server.shutdown()
    return buttons, len(files), full_h


out.mkdir(parents=True, exist_ok=True)
before = shoot(master / "src/gotg/service/static", "shot-before")
after = shoot(pr / "src/gotg/service/static", "shot-after")
opened = shoot(pr / "src/gotg/service/static", "shot-after-open", expand=True)

W, H, TOP, PAD = 1000, 760, 92, 30
panels = [
    ("Before: master", f"{before[0]} Download buttons, one per file of {before[1]}; page is {before[2]} px tall", "shot-before"),
    ("After: this PR", f"{after[0]} Download button (the whole game as one .zip); " + ("fits on one screen" if after[2] <= H else f"page is {after[2]} px tall"), "shot-after"),
    ("After: Files opened", f"the {opened[1]} files are still listed, with no buttons", "shot-after-open"),
]
s = 0.6
pw, ph = W * s, H * s
total_w = int(PAD + len(panels) * (pw + PAD))
total_h = int(TOP + ph + PAD + 30)
svg = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="{total_w}" height="{total_h}">',
       f'<rect width="100%" height="100%" fill="#ffffff"/>',
       f'<text x="{PAD}" y="34" font-family="DejaVu Sans" font-size="22" font-weight="bold">Game page of a 130-file game (mock row shaped like xboxseries/world.grand_theft_auto_vi, 209 GB)</text>']
for i, (title, legend, img) in enumerate(panels):
    x = PAD + i * (pw + PAD)
    data = base64.b64encode((out / f"{img}.png").read_bytes()).decode()
    svg += [f'<text x="{x}" y="68" font-family="DejaVu Sans" font-size="18" font-weight="bold" fill="{"#b00020" if i == 0 else "#1b6e20"}">{title}</text>',
            f'<text x="{x}" y="88" font-family="DejaVu Sans" font-size="12.5" fill="#333">{legend}</text>',
            f'<image x="{x}" y="{TOP}" width="{pw}" height="{ph}" xlink:href="data:image/png;base64,{data}"/>',
            f'<rect x="{x}" y="{TOP}" width="{pw}" height="{ph}" fill="none" stroke="#888"/>']
svg += [f'<text x="{PAD}" y="{total_h - 12}" font-family="DejaVu Sans" font-size="12" fill="#555">Headless Chromium against tests/web/mock_server.py; counts read from the rendered page.</text>', "</svg>"]
(out / "detail-before-after.svg").write_text("\n".join(svg))
subprocess.run(["rsvg-convert", "-o", str(out / "detail-before-after.png"), str(out / "detail-before-after.svg")], check=True)
print(before, after, opened)
