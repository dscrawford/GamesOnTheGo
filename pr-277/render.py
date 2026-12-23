"""Before/after terminal captures of probe.py on development and on the branch, beside the new screen."""
import sys, os
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
mono = pygame.font.SysFont("dejavusansmono,monospace", 17)
head = pygame.font.SysFont("dejavusans,sans", 24, bold=True)
small = pygame.font.SysFont("dejavusans,sans", 17)
W = 1000
def panel(title, legend, path, colour):
    lines = open(path).read().rstrip("\n").split("\n")
    h = 90 + 24 * len(lines) + 20
    s = pygame.Surface((W, h)); s.fill((18, 18, 20))
    s.blit(head.render(title, True, colour), (20, 14))
    s.blit(small.render(legend, True, (150, 150, 158)), (20, 46))
    for i, l in enumerate(lines):
        c = (232, 232, 236) if l.startswith("$") else ((232, 120, 100) if "->" in l and "Before" in title else ((120, 210, 140) if "->" in l else (190, 190, 196)))
        s.blit(mono.render(l, True, c), (20, 84 + 24 * i))
    return s
b = panel("Before: development", "probe.py run against development's gotg_ui", sys.argv[1], (232, 120, 100))
a = panel("After: fix/deck-install-second-session", "the same probe.py against this branch", sys.argv[2], (120, 210, 140))
shot = pygame.image.load(sys.argv[3]); shot = pygame.transform.smoothscale(shot, (640, 400))
cap = head.render("After: what the second GOTG shows (4 s), from alone.tell()", True, (120, 210, 140))
H = b.get_height() + a.get_height() + 400 + 80
out = pygame.Surface((W, H)); out.fill((40, 40, 46))
y = 0
for p in (b, a):
    out.blit(p, (0, y)); y += p.get_height() + 4
out.blit(cap, (20, y + 12)); out.blit(shot, ((W - 640) // 2, y + 50))
pygame.image.save(out, sys.argv[4])
