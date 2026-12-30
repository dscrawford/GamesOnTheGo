"""Lays the six panels out: before | after, then the chooser Steam's game entry opens."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
d = sys.argv[1]
rows = [("before-menu", "after-menu"), ("before-mods", "after-mods"), ("after-chooser", "after-chooser-mods")]
img = {n: pygame.image.load(f"{d}/{n}.png") for r in rows for n in r}
w, h = img["after-menu"].get_size()
out = pygame.Surface((2 * w + 10, 3 * h + 20)); out.fill((10, 10, 12))
for y, r in enumerate(rows):
    for x, n in enumerate(r):
        out.blit(img[n], (x * (w + 10), y * (h + 10)))
pygame.image.save(out, sys.argv[2])
