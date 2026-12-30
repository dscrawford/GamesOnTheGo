"""Before/after terminal captures of gotg steam sync, from scenario runs of each branch's client."""
import os, re, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
font = pygame.font.Font('/nix/store/nq6mpmxaqgkr374a3sxhlf1h9jsy2rgh-dejavu-fonts-2.37/share/fonts/truetype/DejaVuSansMono.ttf', 14)
def lines(path):
    return [re.sub(r"/tmp/bats-run-\w+/test/1/Games/", "~/Games/", l.rstrip("\n")) for l in open(path)]
def panel(title, legend, body):
    w = 640; h = 60 + 20 * len(body) + 30
    s = pygame.Surface((w, h)); s.fill((24, 24, 28))
    s.blit(pygame.font.Font(None, 30).render(title, True, (255, 255, 255)), (14, 12))
    s.blit(pygame.font.Font(None, 20).render(legend, True, (170, 170, 180)), (14, 38))
    for i, l in enumerate(body):
        colour = (120, 200, 255) if l.startswith("$") else (226, 226, 230)
        s.blit(font.render(l, True, colour), (14, 62 + 20 * i))
    return s
b = lines(sys.argv[1]); a = lines(sys.argv[2])
left = panel("Before: one entry per game", "the same three roots; GTA VI as its default, Sunshine plain only", b)
right = panel("After: the game's entry (--ask), plus one per root", "\"Grand Theft Auto VI\" asks which build unless starred; each root has its own", a)
out = pygame.Surface((left.get_width() + right.get_width() + 10, max(left.get_height(), right.get_height()))); out.fill((10, 10, 12))
out.blit(left, (0, 0)); out.blit(right, (left.get_width() + 10, 0))
pygame.image.save(out, sys.argv[3])
