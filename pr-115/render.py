"""PR #115 visual: the picker's grid on master vs the PR branch, and the logo at icon sizes.

Usage: render.py <master-checkout> <branch-checkout> <out-dir>; runs shot.py from each checkout.
"""
import os, subprocess, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame

before, after, out = sys.argv[1:4]
here = os.path.dirname(os.path.abspath(__file__))
for repo, tag in ((before, "before"), (after, "after")):
    subprocess.run([sys.executable, f"{here}/shot.py", repo, f"{out}/{tag}"], check=True, capture_output=True)

pygame.init()
font = pygame.font.Font(None, 30)
small = pygame.font.Font(None, 22)
BG, FG, DIM = (32, 34, 40), (235, 235, 240), (160, 162, 170)

def titled(surface, title, legend):
    w, h = surface.get_size()
    card = pygame.Surface((w, h + 70)); card.fill(BG)
    card.blit(font.render(title, True, FG), (8, 8))
    card.blit(small.render(legend, True, DIM), (8, 38))
    card.blit(surface, (0, 70))
    return card

b = pygame.image.load(f"{out}/before-grid.png")
a = pygame.image.load(f"{out}/after-grid.png")
cards = [titled(b, "Before: master", "Top-left corner of the grid is empty."),
         titled(a, "After: feat/picker-logo", "logo.svg drawn by display.logo at layout.mark, lined up with the first tile.")]
sheet = pygame.Surface((sum(c.get_width() for c in cards) + 20, cards[0].get_height())); sheet.fill(BG)
sheet.blit(cards[0], (0, 0)); sheet.blit(cards[1], (cards[0].get_width() + 20, 0))
pygame.image.save(sheet, f"{out}/grid-before-after.png")

# Zoomed strip so the 39 px logo is legible.
strip = pygame.Rect(0, 0, 420, 50)
crops = [pygame.transform.scale(s.subsurface(strip), (strip.w * 3, strip.h * 3)) for s in (b, a)]
labels = [("Before: top strip, 3x", "Nothing at the top left."), ("After: top strip, 3x", "The logo at its real size, scaled up 3x without smoothing.")]
cards = [titled(c, *l) for c, l in zip(crops, labels)]
z = pygame.Surface((cards[0].get_width(), sum(c.get_height() for c in cards) + 10)); z.fill(BG)
z.blit(cards[0], (0, 0)); z.blit(cards[1], (0, cards[0].get_height() + 10))
pygame.image.save(z, f"{out}/strip-zoom.png")

sizes = [256, 64, 32, 16]
logo = f"{after}/src/ui/assets/logo.svg"
row = pygame.Surface((sum(sizes) + 40 * len(sizes), 300)); row.fill(BG)
x = 20
for s in sizes:
    row.blit(pygame.image.load_sized_svg(logo, (s, s)), (x, 20 + (256 - s)))
    row.blit(small.render(f"{s}px", True, DIM), (x, 280))
    x += s + 40
pygame.image.save(titled(row, "After: logo.svg as rendered by pygame-ce", "Sizes from the window icon (64) down to a taskbar's 16."), f"{out}/logo-sizes.png")
