"""Screenshot the library header: no WebHID grant yet, then a fake Puck reporting A held."""

import sys

from playwright.sync_api import sync_playwright

BASE, OUT, MODE = sys.argv[1], sys.argv[2], sys.argv[3]

# A stand-in navigator.hid: "none" has nothing granted; "live" has a Puck that
# sends one state report (D-pad right held) a moment after the page opens.
FAKE = """
(() => {
  const mode = %r;
  const hid = new EventTarget();
  const puck = new EventTarget();
  Object.assign(puck, { vendorId: 0x28de, productId: 0x1304, opened: false,
    open: async () => { puck.opened = true; }, sendFeatureReport: async () => {} });
  hid.getDevices = async () => (mode === "live" ? [puck] : []);
  hid.requestDevice = async () => [];
  Object.defineProperty(Navigator.prototype, "hid", { get: () => hid });
  if (mode === "live") {
    const send = (bits) => {
      const v = new DataView(new ArrayBuffer(49)); v.setUint32(1, bits, true);
      const e = new Event("inputreport"); e.reportId = 0x42; e.data = v; puck.dispatchEvent(e);
    };
    setTimeout(() => send(0), 1500);
    setTimeout(() => send(0x800), 1700);
    setTimeout(() => send(0), 1800);
  }
})();
"""

with sync_playwright() as p:
    browser = p.chromium.launch()
    page = browser.new_page(viewport={"width": 1280, "height": 520})
    if MODE != "before":
        page.add_init_script(FAKE % MODE)
    page.goto(f"{BASE}/auth/login?as=admin")
    page.goto(f"{BASE}/ui/")
    page.wait_for_selector(".tile")
    page.wait_for_timeout(2500)
    page.screenshot(path=OUT)
    browser.close()
