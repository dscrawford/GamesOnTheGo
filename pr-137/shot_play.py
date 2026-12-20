"""Screenshot the real player on a phone-sized touch screen: shot_play.py <url> <out.png> [wait_s]"""
import sys, time
from playwright.sync_api import sync_playwright

url, out = sys.argv[1], sys.argv[2]
wait = float(sys.argv[3]) if len(sys.argv) > 3 else 25
with sync_playwright() as p:
    b = p.chromium.launch(args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--ignore-gpu-blocklist", "--autoplay-policy=no-user-gesture-required"])
    ctx = b.new_context(viewport={"width": 412, "height": 915}, device_scale_factor=2, is_mobile=True, has_touch=True,
                        user_agent="Mozilla/5.0 (Android 17; Mobile; rv:162.0) Gecko/162.0 Firefox/162.0")
    page = ctx.new_page()
    page.on("console", lambda m: print("console:", m.text) if m.type in ("error", "warning") else None)
    page.goto(url)
    time.sleep(wait)
    print("status:", page.locator("#status").text_content(), "| error:", page.locator("#error").text_content())
    print("game box:", page.locator("#game").bounding_box())
    c = page.locator("#game canvas")
    print("canvas:", c.first.bounding_box() if c.count() else None)
    page.screenshot(path=out)
    b.close()
