"""Render the picker's leave hint as B is held, from the checkout given."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
src, title, out = sys.argv[1], sys.argv[2], sys.argv[3]
sys.path.insert(0, os.path.join(src, "src/ui"))
import pygame
from gotg_ui import leaving
from gotg_ui.draw_grid import draw_leaving
pygame.init()
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
TIMES = [0.25, 0.5, 1.0, 2.0, 3.0]
W, H = 520, 120
sheet = pygame.Surface((W, 90 + H * len(TIMES)))
sheet.fill((12, 12, 16))
big, small = pygame.font.Font(None, 36), pygame.font.Font(None, 26)
sheet.blit(big.render(f"{title}: HOLD_SECONDS = {leaving.HOLD_SECONDS}", True, (240, 240, 240)), (16, 14))
sheet.blit(small.render("Legend: ring = the hold filling; LEAVES = the picker exits", True, (170, 170, 180)), (16, 52))
for i, t in enumerate(TIMES):
    held = leaving.Leaving().down(10_000.0)
    now = 10_000.0 + t
    tile = pygame.Surface((W, H)); tile.fill((24, 24, 30))
    draw_leaving(tile, font_at, held.progress(now))
    gone = held.left(now)
    tile.blit(small.render(f"B held {t:g}s" + ("  -> LEAVES" if gone else ""), True,
                           (255, 110, 110) if gone else (200, 200, 210)), (12, 10))
    sheet.blit(tile, (0, 90 + i * H))
pygame.image.save(sheet, out)
print(out)
