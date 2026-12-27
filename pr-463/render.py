"""Before/after of Select on the picker grid, drawn with the branch's own draw functions."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
sys.path.insert(0, sys.argv[1] + "/src/ui"); sys.path.insert(0, sys.argv[1] + "/src")
import pygame
pygame.init()
from gotg_ui.browser import Browser
from gotg_ui.catalog import Game, Library
from gotg_ui.draw_grid import draw
from gotg_ui.gridview import GridView
from gotg_ui import refreshing
W, H = 1280, 800
titles = ["Majora's Mask", "Super Mario Sunshine", "Metroid Fusion", "Wind Waker", "Rogue Squadron",
          "Paper Mario", "Banjo-Kazooie", "Mario Kart DS", "F-Zero GX", "Pikmin", "Sonic Adventure 2", "Kirby"]
games = [Game(id=f"usa.g{i:02}", platform="n64", title=t, handler="x") for i, t in enumerate(titles)]
browser = Browser(Library(games), installed={g.key for g in games[:5]})
fonts = {}
def font_at(size):
    return fonts.setdefault(size, pygame.font.Font(None, size))
def frame(chip):
    s = pygame.Surface((W, H))
    draw(s, font_at, GridView(browser.grid, None, browser.status, browser.installed, {}, set(), chip))
    return s
out = sys.argv[2]
before = frame(refreshing.REFRESHING)  # Select pressed: it starts at once
if len(sys.argv) > 3:
    from gotg_ui.draw_grid import draw_select_menu
    from gotg_ui.select_menu import SelectMenu
    after = frame(None)
    draw_select_menu(after, SelectMenu.open(refreshing.REFRESH).move(1), font_at)
    pygame.image.save(after, out)
else:
    pygame.image.save(before, out)
