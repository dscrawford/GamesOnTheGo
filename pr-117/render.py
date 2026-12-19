"""Side-by-side panels from the e2e and picker screenshots: render.py <out.png> <title> (<label> <png>)..."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
out, title, rest = sys.argv[1], sys.argv[2], sys.argv[3:]
panels = [(rest[i], pygame.image.load(rest[i + 1])) for i in range(0, len(rest), 2)]
W, GAP, HEAD, CAP = 760, 24, 64, 44
scaled = [(l, pygame.transform.smoothscale(im, (W, int(im.get_height() * W / im.get_width())))) for l, im in panels]
H = max(s.get_height() for _, s in scaled)
sheet = pygame.Surface((GAP + len(scaled) * (W + GAP), HEAD + CAP + H + GAP))
sheet.fill((245, 245, 247))
font = pygame.font.Font(None, 40); small = pygame.font.Font(None, 30)
sheet.blit(font.render(title, True, (20, 20, 24)), (GAP, 20))
for i, (label, s) in enumerate(scaled):
    x = GAP + i * (W + GAP)
    sheet.blit(small.render(label, True, (40, 40, 48)), (x, HEAD + 8))
    sheet.blit(s, (x, HEAD + CAP))
pygame.image.save(sheet, out)
