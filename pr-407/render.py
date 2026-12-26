"""Before/after: Super Mario 64's menu reopened after Install with Mods: native chosen."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
repo = sys.argv[1]
sys.path[:0] = [f"{repo}/src/ui", f"{repo}/src"]
os.environ["GOTG_UI_ENV"] = f"{repo}/src/client/env"
import pygame
from gotg_ui.catalog import Game
from gotg_ui.draw_grid import draw_menu
from gotg_ui.menu import Menu
from gotg_ui.variants import describe, listed, plain_and_default

pygame.init()
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))

g = Game(id="usa.super_mario_64", platform="n64", title="Super Mario 64", handler="single_file")
variants, _ = listed(g)
plain, default = plain_and_default(g, variants)
chosen = "pc"  # what Install was pressed on

def menu(last):
    return Menu(g, 0, True, variants, plain_runs=plain, default_variant=default, last_variant=last, shown=describe(g, variants))

W, H = 560, 520
out = pygame.Surface((2 * W, H))
out.fill((18, 18, 24))
for i, (title, last, legend) in enumerate([
    ("Before: menu reopened after Install", None, "Mods: back on the default; Play runs it"),
    ("After: menu reopened after Install", chosen, "Mods: on the build installed; Play runs it"),
]):
    pane = pygame.Surface((W, H)); pane.fill((18, 18, 24))
    m = menu(last)
    tile = pygame.Rect(30, 90, 150, 200)
    pygame.draw.rect(pane, (60, 60, 80), tile, border_radius=8)
    pane.blit(font_at(22).render("Super Mario 64", True, (220, 220, 220)), (tile.x + 8, tile.bottom - 26))
    draw_menu(pane, m, [tile], font_at)
    pane.blit(font_at(30).render(title, True, (255, 255, 255)), (20, 20))
    pane.blit(font_at(22).render(f"Install was pressed on Mods: {m.label(chosen)}", True, (170, 170, 190)), (20, 54))
    colour = (230, 110, 100) if last is None else (120, 220, 140)
    pane.blit(font_at(24).render(legend, True, colour), (20, H - 40))
    out.blit(pane, (i * W, 0))
pygame.draw.line(out, (90, 90, 110), (W, 0), (W, H), 2)
pygame.image.save(out, sys.argv[2])
