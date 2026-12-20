"""Before/after of the overlay's controller drawings and seat icons, at the height the overlay draws them."""
import glob, io, os, subprocess, sys
from PIL import Image, ImageDraw, ImageFont
viz, font_path, out = sys.argv[1], sys.argv[2], sys.argv[3]
F = lambda s: ImageFont.truetype(font_path, s)
BG, INK, DIM, NEW = (24, 26, 32), (235, 235, 240), (140, 145, 160), (255, 180, 60)

def svg(path, h):
    png = subprocess.run(['rsvg-convert', '-h', str(h), path], capture_output=True, check=True).stdout
    return Image.open(io.BytesIO(png)).convert('RGBA')

def fill(im):
    bb = im.getchannel('A').point(lambda a: 255 if a > 8 else 0).getbbox()
    return (bb[2] - bb[0]) / im.width, (bb[3] - bb[1]) / im.height

def fitted(path, h, slot_w, k=0.92):
    # fill_slot in icons.rs: what is drawn, fitted to the slot
    big = svg(path, 4 * h); bb = big.getchannel('A').getbbox(); c = big.crop(bb)
    s = min(slot_w / c.width, h / c.height) * k
    c = c.resize((max(1, round(c.width * s)), max(1, round(c.height * s))), Image.LANCZOS)
    slot = Image.new('RGBA', (slot_w, h)); slot.alpha_composite(c, ((slot_w - c.width) // 2, (h - c.height) // 2))
    return slot

def silhouette(im, colour):
    flat = Image.new('RGBA', im.size, colour); flat.putalpha(im.getchannel('A')); return flat

# 1: console drawings, each at one height (scene.rs labelled_layout fits the canvas height)
H = 110
names = sorted(os.path.basename(p) for p in glob.glob(f'{viz}/after/controllers/*.svg'))
rows = []
for n in names:
    b, a = svg(f'{viz}/before/controllers/{n}', H), svg(f'{viz}/after/controllers/{n}', H)
    rows.append((n[:-4], b, a, fill(b), fill(a)))
colw = max(max(r[1].width, r[2].width) for r in rows) + 40
W, top, rh = max(170 + 2 * colw, 1100), 110, H + 46
img = Image.new('RGB', (W, top + rh * len(rows) + 20), BG); d = ImageDraw.Draw(img)
d.text((20, 14), 'Overlay controller drawings at the one height the overlay draws them', font=F(26), fill=INK)
d.text((20, 50), 'Dashed box = the canvas the overlay sizes to. % = height of that canvas the pad fills. Orange = changed by this PR.', font=F(16), fill=DIM)
d.text((170, 80), 'Before (master)', font=F(20), fill=INK); d.text((170 + colw, 80), 'After (this branch)', font=F(20), fill=INK)
for i, (n, b, a, fb, fa) in enumerate(rows):
    y = top + i * rh; changed = abs(fb[1] - fa[1]) > 0.02
    d.text((20, y + H // 2 - 10), n, font=F(18), fill=NEW if changed else INK)
    for j, (im, f) in enumerate(((b, fb), (a, fa))):
        x = 170 + j * colw
        for k in range(0, im.width, 10): d.line((x + k, y, x + min(k + 5, im.width), y), fill=DIM); d.line((x + k, y + H, x + min(k + 5, im.width), y + H), fill=DIM)
        for k in range(0, H, 10): d.line((x, y + k, x, y + min(k + 5, H)), fill=DIM); d.line((x + im.width, y + k, x + im.width, y + min(k + 5, H)), fill=DIM)
        img.paste(im, (x, y), im)
        d.text((x, y + H + 6), f'fills {f[1]:.0%} of height', font=F(15), fill=(NEW if changed and j else DIM))
img.save(f'{out}/drawings.png')

# 2: seat icons in the bar, white silhouettes in seat colours at one height
H = 72
icons = sorted(glob.glob(f'{viz}/before/icons/*.svg'))
colours = [(90, 170, 255), (255, 110, 110), (110, 220, 140), (240, 200, 80)]
slot = lambda p: round(svg(p, H).width)
W = 40 + sum(slot(p) + 18 for p in icons)
img = Image.new('RGB', (max(W, 900), 360), BG); d = ImageDraw.Draw(img)
d.text((20, 14), 'Seat icons in the overlay bar, all drawn at one height', font=F(26), fill=INK)
d.text((20, 50), 'Dashed box = the slot each seat gets (unchanged). After: what is drawn is fitted to the slot (icons.rs fill_slot).', font=F(16), fill=DIM)
for row, label in enumerate(('Before', 'After')):
    y = 110 + row * 120; x = 20
    d.text((20, y - 26), label, font=F(20), fill=INK)
    for i, p in enumerate(icons):
        w = slot(p); im = svg(p, H) if row == 0 else fitted(p, H, w)
        d.rectangle((x, y, x + w - 1, y + H - 1), outline=(60, 64, 76))
        s = silhouette(im, colours[i % 4]); img.paste(s, (x, y), s)
        d.text((x, y + H + 4), os.path.basename(p)[:-4][:9], font=F(12), fill=DIM)
        x += w + 18
img.save(f'{out}/icons.png')
