import os; os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
f, small = pygame.font.Font(None, 34), pygame.font.Font(None, 26)
cells = [("Before: Asking your machines… (static)", "web-before-asking.png"), ("After: the same line with a spinner", "web-after-asking.png"),
         ("Before: each machine's 'asking…' chip, static", "web-before-reach.png"), ("After: each chip spins until its reach lands", "web-after-reach.png")]
W, H, T = 900, 620, 44
out = pygame.Surface((2 * W + 12, 2 * (H + T) + 12 + 40)); out.fill((18, 18, 20))
out.blit(small.render("Web detail page, Stream chosen; /stream/hosts?game= and /reach held back by the test to show the wait. Mock server, PR branch vs master.", True, (150, 150, 158)), (12, 12))
for i, (title, path) in enumerate(cells):
    x, y = (i % 2) * (W + 12), 40 + (i // 2) * (H + T + 12)
    out.blit(f.render(title, True, (232, 232, 236)), (x + 12, y + 10))
    out.blit(pygame.image.load(path), (x, y + T))
pygame.image.save(out, "web.png")
