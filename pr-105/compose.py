"""Stack the harness screenshots into one titled before/after PNG with the measured facts as captions."""
import json, sys
from PIL import Image, ImageDraw, ImageFont
before, after, out = json.loads(sys.argv[1]), json.loads(sys.argv[2]), sys.argv[3]
font = ImageFont.truetype(sys.argv[4], 30); small = ImageFont.truetype(sys.argv[4], 24)
def yes(b): return "yes" if b else "no"
panels = [
  ("Before: menu bar hidden on a phone (844x390 landscape)", "before-hidden.png",
   f"☰ {before['button'][0]:.0f}x{before['button'][1]:.0f} px, opacity {before['button'][2]} · swipe up from bottom edge opens bar: {yes(before['edge_swipe_up_opens'])}"),
  ("After: menu bar hidden", "after-hidden.png",
   f"☰ {after['button'][0]:.0f}x{after['button'][1]:.0f} px, opacity {after['button'][2]}, inset by safe-area"),
  ("After: one swipe up from the bottom edge", "after-swiped.png",
   f"bar opens: {yes(after['edge_swipe_up_opens'])} · swipe down closes: {yes(after['swipe_down_closes'])} · mid-screen swipe ignored: {yes(after['mid_screen_swipe_up_ignored'])} · ☰ tap/tap toggles: {yes(after['tap_opens_then_tap_closes'])}"),
]
imgs = [Image.open(p) for _, p, _ in panels]
W = max(i.width for i in imgs); H = sum(i.height + 110 for i in imgs) + 60
c = Image.new("RGB", (W, H), "#111"); d = ImageDraw.Draw(c); y = 10
d.text((20, y), "Legend: real EmulatorJS 4.2.3 CSS + this branch's /play/ CSS and app.js; a stand-in div replaces the game canvas.", font=small, fill="#aaa"); y += 50
for (title, _, cap), im in zip(panels, imgs):
    d.text((20, y), title, font=font, fill="#fff"); y += 45
    c.paste(im, (0, y)); y += im.height + 8
    d.text((20, y), cap, font=small, fill="#9cf"); y += 57
c.save(out)
