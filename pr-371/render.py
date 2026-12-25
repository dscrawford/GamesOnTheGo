"""Before/after terminal capture for PR #371: python render.py <before.txt> <after.txt> <out.png>."""
import os
import sys

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
import pygame

pygame.init()
before, after, out = open(sys.argv[1]).read().splitlines(), open(sys.argv[2]).read().splitlines(), sys.argv[3]
mono = pygame.font.SysFont("dejavusansmono,monospace", 18)
bold = pygame.font.SysFont("dejavusans,sans", 22, bold=True)
W, pad, lh = 1000, 20, 26
panels = [("Before (development): the client outlives its timeout", before, (230, 120, 110)),
          ("After (#371): SIGTERM, then SIGKILL, and reaped", after, (120, 210, 140))]
H = pad + sum(40 + lh * len(lines) + pad for _, lines, _ in panels) + 30
img = pygame.Surface((W, H))
img.fill((24, 26, 32))
y = pad
for title, lines, colour in panels:
    img.blit(bold.render(title, True, colour), (pad, y))
    y += 40
    pygame.draw.rect(img, (12, 13, 16), (pad, y - 6, W - 2 * pad, lh * len(lines) + 12))
    for line in lines:
        img.blit(mono.render(line, True, (220, 220, 220)), (pad + 10, y))
        y += lh
    y += pad
legend = "Legend: the same probe (probe.py) run on each branch; output captured verbatim."
img.blit(mono.render(legend, True, (150, 150, 160)), (pad, y))
pygame.image.save(img, out)
