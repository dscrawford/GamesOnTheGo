"""Side-by-side panels with titles and a legend: compose.py OUT LEGEND (TITLE PNG CROP_H)..."""

import os
import sys

os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame  # noqa: E402

pygame.init()
pygame.display.set_mode((1, 1))
out, legend, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
panels = []
for i in range(0, len(rest), 3):
    title, path, crop = rest[i], rest[i + 1], int(rest[i + 2])
    img = pygame.image.load(path)
    img = img.subsurface((0, 0, img.get_width(), min(crop, img.get_height()))).copy()
    panels.append((title, img))
font = pygame.font.SysFont("dejavusans", 30, bold=True)
small = pygame.font.SysFont("dejavusans", 22)
gap, head, foot = 24, 56, 48
w = sum(p.get_width() for _, p in panels) + gap * (len(panels) + 1)
h = max(p.get_height() for _, p in panels) + head + foot + gap
canvas = pygame.Surface((w, h))
canvas.fill((245, 245, 245))
x = gap
for title, img in panels:
    canvas.blit(font.render(title, True, (20, 20, 20)), (x, 12))
    canvas.blit(img, (x, head))
    pygame.draw.rect(canvas, (120, 120, 120), (x, head, img.get_width(), img.get_height()), 1)
    x += img.get_width() + gap
canvas.blit(small.render(legend, True, (60, 60, 60)), (gap, h - foot + 8))
pygame.image.save(canvas, out)
