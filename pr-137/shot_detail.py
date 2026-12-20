"""Screenshot the SPA's game page on a phone: shot_detail.py <url> <out.png>"""
import sys, time
from playwright.sync_api import sync_playwright

url, out = sys.argv[1], sys.argv[2]
with sync_playwright() as p:
    b = p.chromium.launch()
    ctx = b.new_context(viewport={"width": 412, "height": 915}, device_scale_factor=2, is_mobile=True, has_touch=True)
    page = ctx.new_page()
    page.goto(url)
    time.sleep(4)
    print("menu:", page.locator(".menu").inner_text().replace("\n", " | "))
    page.screenshot(path=out)
    b.close()
