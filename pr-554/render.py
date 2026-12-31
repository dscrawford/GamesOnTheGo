"""Before/after of GOTG's window during a first-run port setup, from the branch's real model and drawing."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
sys.path[:0] = [sys.argv[1] + "/src/ui", sys.argv[1] + "/src"]
import pygame
pygame.init()
from gotg_ui import draw_staying
from gotg_ui.staying import Stay

TITLE = "Legend Of Zelda - The Wind Waker HD"
W, H = 1280, 800
def shot(word, t=1.3, **kw):
    s = pygame.Surface((W, H))
    draw_staying.draw(s, Stay(TITLE, 10_000.0, word=word, **kw).words(10_000.0), t)
    return s
panels = [
    ('Before: still compiling, yet it says "is running"', shot("started")),
    ("After: says Starting, with the step", shot("preparing Compiling the game code 10%")),
    ("After: B stops the setup, after asking", shot("preparing Compiling the game code 10%", asking=True)),
]
scale = 0.75
head = 70
pw, ph = int(W * scale), int(H * scale)
out = pygame.Surface((pw, len(panels) * (ph + head)))
out.fill((250, 250, 250))
font = pygame.font.Font(None, 40)
for i, (label, s) in enumerate(panels):
    y = i * (ph + head)
    out.blit(font.render(label, True, (20, 20, 20)), (16, y + 20))
    out.blit(pygame.transform.smoothscale(s, (pw, ph)), (0, y + head))
pygame.image.save(out, sys.argv[2])
