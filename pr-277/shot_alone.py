import sys, pygame
from gotg_ui import alone, display
real_open, real_quit, got = display.open, pygame.quit, {}
def opened(*a, **k):
    got["s"] = real_open(*a, **k); return got["s"]
display.open = opened
pygame.quit = lambda: (pygame.image.save(got["s"].surface, sys.argv[1]), real_quit())
alone.tell(0.2)
