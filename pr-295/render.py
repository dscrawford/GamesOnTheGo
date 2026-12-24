"""Before/after of probe.bats (tests/client helper, stub nix) on development and on the PR branch."""
import sys, os
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
mono = pygame.font.SysFont("dejavusansmono,monospace", 17)
head = pygame.font.SysFont("dejavusans,sans", 24, bold=True)
small = pygame.font.SysFont("dejavusans,sans", 17)
W = 1040
def panel(title, legend, path, colour):
    lines = open(path).read().rstrip("\n").split("\n")
    h = 90 + 24 * len(lines) + 16
    s = pygame.Surface((W, h)); s.fill((18, 18, 20))
    s.blit(head.render(title, True, colour), (20, 14))
    s.blit(small.render(legend, True, (150, 150, 158)), (20, 46))
    for i, l in enumerate(lines):
        c = (130, 200, 255) if l.startswith("$") else (120, 120, 128) if l.startswith("#") else (255, 200, 120) if "->" in l else (220, 220, 224)
        s.blit(mono.render(l, True, c), (20, 86 + 24 * i))
    return s
a = panel("Before (development): install leaves the GL to the launch", "ready says ready, so gotg play fetches the mesa after the picker's window is gone", sys.argv[1], (240, 110, 110))
b = panel("After (fix/deck-first-play-gl): install fetches it, ready waits for it", "Stub nix: its mesa never lands in /nix/store, so ready stays 1 here; on a Deck it lands and ready says ready", sys.argv[2], (120, 220, 140))
out = pygame.Surface((W, a.get_height() + b.get_height() + 8)); out.fill((60, 60, 66))
out.blit(a, (0, 0)); out.blit(b, (0, a.get_height() + 8))
pygame.image.save(out, sys.argv[3])
