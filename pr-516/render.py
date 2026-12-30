"""Render Select's drop-down from a checkout's real gotg_ui: python render.py <tree> <out.png> <title>."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
tree, out, title = sys.argv[1:4]
sys.path[:0] = [f"{tree}/src/ui", f"{tree}/src"]
import pygame
from gotg_ui import refreshing, select_menu, theme
from gotg_ui.draw_grid import draw_select_menu, select_rects
from gotg_ui.select_menu import SelectMenu
pygame.init(); pygame.display.set_mode((1, 1))
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
if hasattr(refreshing, "NOTHING"):
    states = [("update waiting", (refreshing.UPDATE,)), ("no update waiting", (refreshing.REFRESH,)),
              ("while it runs", (refreshing.NOTHING,))]
else:
    states = [("update waiting", (refreshing.UPDATE,)), ("no update waiting", (refreshing.CHECK,)),
              ("check running", (refreshing.CHECK, refreshing.CHECK)),
              ("catalog refresh running", (refreshing.UPDATE, refreshing.CATALOG))]
size = (1280, 800)
tiles = []
for name, args in states:
    menu = SelectMenu.open(*args)
    s = pygame.Surface(size); s.fill(theme.BACKGROUND)
    draw_select_menu(s, menu, font_at)
    rows = select_rects(menu, font_at, size)
    x, y = rows[0][0] - 12, rows[0][1] - 16
    w, h = rows[0][2] + 24, rows[-1][1] + rows[-1][3] - y + 12
    crop = s.subsurface((x, y, w, h)).copy()
    lab = font_at(24).render(f"{name}  ({len(menu.rows)} rows)", True, (200, 200, 200))
    tiles.append((lab, crop))
pad = 20
LEG = "Drawn by draw_grid.draw_select_menu from this tree; greyed rows cannot be pressed."
W = max([font_at(34).size(title)[0], font_at(20).size(LEG)[0]] + [max(l.get_width(), c.get_width()) for l, c in tiles]) + 2 * pad
H = 60 + sum(l.get_height() + c.get_height() + 30 for l, c in tiles) + 40
img = pygame.Surface((W, H)); img.fill((30, 30, 34))
img.blit(font_at(34).render(title, True, (255, 255, 255)), (pad, 16))
yy = 60
for l, c in tiles:
    img.blit(l, (pad, yy)); yy += l.get_height() + 6
    img.blit(c, (pad, yy)); yy += c.get_height() + 24
img.blit(font_at(20).render(LEG, True, (150, 150, 150)), (pad, H - 30))
pygame.image.save(img, out)
