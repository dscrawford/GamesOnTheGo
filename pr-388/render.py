"""Render the picker's Mods lists from one checkout: python render.py <repo> <out.png> <title>."""
import inspect, os, sys
from pathlib import Path
os.environ["SDL_VIDEODRIVER"] = "dummy"
repo, out, title = Path(sys.argv[1]), sys.argv[2], sys.argv[3]
sys.path[:0] = [str(repo / "src" / "ui"), str(repo / "src")]
import pygame
from gotg_ui.catalog import Game
from gotg_ui import variants as V
from gotg_ui.menu import Menu, MODS
from gotg_ui.draw_grid import draw_menu, menu_rects
pygame.init()
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
env = repo / "src" / "client" / "env"
GAMES = [("n64", "usa.super_mario_64", "Super Mario 64"), ("gamecube", "usa.animal_crossing", "Animal Crossing"),
         ("n64", "usa.mario_party_3", "Mario Party 3"), ("switch", "world.legend_of_zelda_breath_of_the_wild", "Breath of the Wild")]
has_shown = "shown" in inspect.signature(Menu).parameters
has_labels = has_shown or "labels" in inspect.signature(Menu).parameters
panels = []
for platform, gid, name in GAMES:
    game = Game(id=gid, platform=platform, title=name, handler="single_file")
    names, _ = V.listed(game, env)
    kw = {"shown": V.describe(game, names, env)} if has_shown else {"labels": V.labels_for(game, names, env)}
    states = []
    m = Menu(game, 0, variants=names, **kw); states.append(("menu", m))
    m = Menu(game, 0, variants=names, **kw); m.confirm(); states.append(("Mods open", m))
    if has_labels:
        rows = [v for _, v in m.actions]
        split = next((i for i, v in enumerate(rows) if v.startswith(("split:", "group:"))), None)
        if split is not None:
            m = Menu(game, 0, variants=names, **kw); m.confirm(); m.select(split); m.confirm(); m.select(2)
            states.append(("first drop-down opened", m))
            m = Menu(game, 0, variants=names, **kw); m.confirm(); m.select(split); m.confirm(); m.select(2); m.confirm()
            states.append(("its second choice chosen", m))
    panels.append((name, states))
W, ROWH = 330, 330
screen = pygame.Surface((40 + W * 4, 70 + ROWH * len(panels)))
screen.fill((18, 18, 24))
screen.blit(font_at(34).render(title, True, (240, 240, 240)), (20, 14))
screen.blit(font_at(20).render("Picker game menu, drawn by draw_menu from this checkout's env files (variants.listed with labels_for, or describe where the checkout has it)", True, (160, 160, 170)), (20, 44))
for r, (name, states) in enumerate(panels):
    y0 = 70 + r * ROWH
    screen.blit(font_at(24).render(name, True, (255, 210, 120)), (20, y0 + 4))
    for c, (what, m) in enumerate(states):
        x0 = 20 + c * W
        screen.blit(font_at(18).render(what, True, (150, 150, 160)), (x0, y0 + 28))
        tile = pygame.Rect(x0 - 200, y0 + 40, 190, 150)
        surf = pygame.Surface((W - 10, ROWH - 50)); surf.fill((18, 18, 24))
        rects = menu_rects(m, [pygame.Rect(-200, 0, 190, 0)], font_at)
        m.tile_index = 0
        draw_menu(surf, m, [pygame.Rect(-195, (ROWH - 50) // 2 - 0, 190, 0)], font_at)
        screen.blit(surf, (x0, y0 + 46))
pygame.image.save(screen, out)
