"""Side-by-side before/after with titles and a legend line."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
d = sys.argv[1]
a, b = pygame.image.load(f"{d}/raw-before.png"), pygame.image.load(f"{d}/raw-after.png")
sa, sb = [pygame.transform.smoothscale(x, (x.get_width() * 3 // 5, x.get_height() * 3 // 5)) for x in (a, b)]
w, h = sa.get_width(), sa.get_height()
out = pygame.Surface((2 * w + 30, h + 110)); out.fill((245, 245, 245))
f, g = pygame.font.Font(None, 34), pygame.font.Font(None, 24)
out.blit(f.render("Before: Select starts a catalog refresh at once", True, (20, 20, 20)), (10, 12))
out.blit(f.render("After: Select opens Update / Sync Steam", True, (20, 20, 20)), (w + 20, 12))
out.blit(sa, (10, 50)); out.blit(sb, (w + 20, 50))
out.blit(g.render("Drawn with the branch's own draw_grid functions (SDL dummy driver). Sync Steam runs `gotg steam sync` on the loader.",
                  True, (60, 60, 60)), (10, h + 70))
pygame.image.save(out, f"{d}/select-before-after.png")
