"""Before/after of the game menu's Stream row and machine chooser, drawn by the
picker's own draw_menu from the given checkout. Usage: render.py <src> <mode> <out>
modes: menu (the game menu), chooser (Stream opened, the v2 fixture landed)."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
src, mode, out = sys.argv[1:4]
sys.path[:0] = [os.path.join(src, "src/ui"), os.path.join(src, "src")]
import pygame
from gotg_ui import streaming
from gotg_ui.catalog import Game
from gotg_ui.draw_grid import draw_menu
from gotg_ui.layout import grid
from gotg_ui.menu import Menu
STREAM = "stream"
from gotg_ui.theme import BACKGROUND, TEXT, TILE, WINDOW

pygame.init()
screen = pygame.Surface(WINDOW)
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
game = Game(id="usa.zelda", platform="n64", title="Zelda: Ocarina of Time", handler="single_file")
kw = {}
if mode != "menu-master":
    hosts = streaming.parse(open(os.path.join(src, "tests/ui/fixtures/stream-hosts.json")).read())
    kw["streamable"] = streaming.others(hosts)
menu = Menu(game, 0, installed=True, **kw)
if mode == "chooser":
    menu.select([v for _, v in menu.actions].index(STREAM))
    menu.confirm()
    fixture = open(os.path.join(src, "tests/ui/fixtures/stream-hosts-v2-game.json")).read()
    menu.heard(streaming.Chooser("n64/usa.zelda").heard(streaming.parse_game(fixture)))
screen.fill(BACKGROUND)
tiles = grid(*WINDOW)
t = tiles[0]
pygame.draw.rect(screen, TILE, (t.x, t.y, t.width, t.height), border_radius=8)
screen.blit(font_at(22).render(game.title[:18], True, TEXT), (t.x + 10, t.y + t.height - 30))
draw_menu(screen, menu, tiles, font_at)
pygame.image.save(screen, out)
"""Before | after | after, cropped to the menu, each titled, with a legend."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
pygame.init()
panels = [("Before: the game menu (master)", "before-menu.png"),
          ("After: Stream under Play", "after-menu.png"),
          ("After: Stream opens the machines", "after-chooser.png")]
crop = pygame.Rect(20, 30, 650, 380)
title_h, legend_h, pad = 40, 44, 12
out = pygame.Surface((pad + len(panels) * (crop.w + pad), title_h + crop.h + legend_h))
out.fill((10, 10, 12))
f = pygame.font.Font(None, 28); s = pygame.font.Font(None, 22)
for i, (title, path) in enumerate(panels):
    x = pad + i * (crop.w + pad)
    out.blit(f.render(title, True, (232, 232, 236)), (x, 10))
    out.blit(pygame.image.load(path).subsurface(crop), (x, title_h))
legend = ("Drawn by the picker's draw_menu from each branch; machines from tests/ui/fixtures/stream-hosts-v2-game.json. "
          "Grey rows cannot be chosen; the cursor starts on the first that can.")
out.blit(s.render(legend, True, (150, 150, 158)), (pad, title_h + crop.h + 14))
pygame.image.save(out, sys.argv[1])
