"""Before/after of the Mother 3 page and player, from screenshots of the real service."""
import sys
from PIL import Image, ImageDraw, ImageFont
d = sys.argv[1]
F = "/run/current-system/sw/share/X11/fonts/DejaVuSans.ttf"
def font(s):
    import glob
    for f in glob.glob("/nix/store/*dejavu-fonts*/share/fonts/truetype/DejaVuSans.ttf"):
        return ImageFont.truetype(f, s)
    return ImageFont.load_default()
panels = [("BEFORE (master): no Mods row; Play runs the Japanese ROM", "before-page.png", "#f38ba8"),
          ("AFTER: Mods: english, and Play carries ?variant=english", "after-page-english.png", "#a6e3a1"),
          ("AFTER, player with variant=english: ROM unzipped, patch fetched, CRC checked\n(this demo ROM is 32 MiB of zeros, so it is refused; the real dump patches)", "after-player.png", "#a6e3a1")]
imgs = [Image.open(f"{d}/{p}").crop((0, 0, 900, 470 if "player" not in p else 120)) for _, p, _ in panels]
W = 940; title_h = 70; pad = 20
H = title_h + sum(i.height + 70 for i in imgs) + pad
out = Image.new("RGB", (W, H), "#181825"); dr = ImageDraw.Draw(out)
dr.text((pad, 18), "PR: Mother 3 English in the web browser (real service, headless Chromium)", fill="#cdd6f4", font=font(22))
y = title_h
for (cap, _, col), im in zip(panels, imgs):
    dr.multiline_text((pad, y), cap, fill=col, font=font(16)); y += 48
    out.paste(im, (pad, y)); dr.rectangle((pad - 2, y - 2, pad + im.width + 1, y + im.height + 1), outline=col, width=3)
    y += im.height + 22
out.save(f"{d}/web-variants.png")
