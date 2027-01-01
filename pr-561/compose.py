"""Stack the header shots under large titles; each legend counts the chips the shot's page showed."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
out = sys.argv[1]
seen = {l.split()[0]: l.split("visible: ")[1] for l in open(f"{out}/visible.txt")}
panels = [("before-app", "Before: the GOTG app (installed from Chrome)"),
          ("after-app", "After: the GOTG app"),
          ("after-tab", "After: GOTG in a normal Chrome tab (no change)")]
pygame.font.init()
font = pygame.font.Font(sys.argv[2], 44)
small = pygame.font.Font(sys.argv[2], 32)
shots = [pygame.image.load(f"{out}/{n}.png") for n, _ in panels]
W = max(s.get_width() for s in shots) + 80
blocks = []
for (n, title), shot in zip(panels, shots):
    names = eval(seen[f"out/{n}.png"])
    words = {"#install-gotg": "Install GOTG", "#steam-connect": "Connect Steam Controller"}
    legend = "Shows: " + ", ".join(words[x] for x in names) if names else "Shows neither Install GOTG nor Connect Steam Controller"
    blocks.append((font.render(title, True, (240, 240, 240)), shot, small.render(legend, True, (170, 170, 170))))
H = sum(t.get_height() + s.get_height() + l.get_height() + 100 for t, s, l in blocks) + 20
img = pygame.Surface((W, H)); img.fill((32, 34, 40))
y = 30
for t, s, l in blocks:
    img.blit(t, (40, y)); y += t.get_height() + 16
    pygame.draw.rect(img, (90, 90, 100), (38, y - 2, s.get_width() + 4, s.get_height() + 4), 2)
    img.blit(s, (40, y)); y += s.get_height() + 14
    img.blit(l, (40, y)); y += l.get_height() + 70
pygame.image.save(img, f"{out}/header.png")
print(W, H)
