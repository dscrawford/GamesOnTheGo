"""Before | after | during, cropped to the menu; then the chip's sentences, top right."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
f = pygame.font.Font(None, 28); s = pygame.font.Font(None, 22)
def row(panels, crop, legend, out_path):
    title_h, legend_h, pad = 40, 44, 12
    out = pygame.Surface((pad + len(panels) * (crop.w + pad), title_h + crop.h + legend_h))
    out.fill((10, 10, 12))
    for i, (title, path) in enumerate(panels):
        x = pad + i * (crop.w + pad)
        out.blit(f.render(title, True, (232, 232, 236)), (x, 10))
        out.blit(pygame.image.load(path).subsurface(crop), (x, title_h))
    out.blit(s.render(legend, True, (150, 150, 158)), (pad, title_h + crop.h + 14))
    pygame.image.save(out, out_path)
row([("Before: desktop lacks Zelda (master)", "before.png"),
     ("After: installs first, choosable", "after.png"),
     ("After: while desktop installs it", "installing.png")],
    pygame.Rect(20, 30, 650, 380),
    "draw_menu from each branch; machines from tests/ui/fixtures/stream-hosts-v2-game.json with desktop's game.installed false. Grey rows cannot be chosen.",
    "chooser.png")
w = pygame.image.load("chip-1.png").get_width()
crop = pygame.Rect(w - 700, 0, 700, 60)
title_h, pad = 34, 10
names = ["posted", "downloading", "building", "installed", "refused (an older host)"]
out = pygame.Surface((crop.w + 260, pad + len(names) * (crop.h + pad) + 40))
out.fill((10, 10, 12))
out.blit(f.render("After: the chip while desktop installs Zelda (HostInstall.words)", True, (232, 232, 236)), (pad, 8))
for i, n in enumerate(names):
    y = title_h + i * (crop.h + pad)
    out.blit(s.render(n, True, (150, 150, 158)), (pad, y + 22))
    out.blit(pygame.image.load(f"chip-{i+1}.png").subsurface(crop), (250, y))
pygame.image.save(out, "chip.png")
