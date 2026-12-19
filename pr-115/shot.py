"""Screenshot the picker's grid and shelf headlessly: shot.py <repo> <out-prefix>."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
repo, out = sys.argv[1], sys.argv[2]
sys.path[:0] = [f"{repo}/src/ui"]
import pygame
pygame.init()
pygame.display.set_mode((1280, 800))
from gotg_ui import draw_grid
from gotg_ui.catalog import Game, Library
from gotg_ui.grid import Grid
from gotg_ui.gridview import GridView
titles = ["Tetris", "Super Mario 64", "The Legend of Zelda: Ocarina of Time", "Metroid Prime", "F-Zero GX",
          "Sonic the Hedgehog", "Chrono Trigger", "Wave Race 64", "Pikmin", "Kirby's Adventure", "Doom"]
games = [Game(f"usa.g{i}", "n64", t, "x") for i, t in enumerate(titles)]
fonts = {}
def font_at(size):
    return fonts.setdefault(size, pygame.font.Font(None, size))
state = Grid(Library(games))
state.selected = 2
view = GridView(state, chip="Update available")
screen = pygame.Surface((1280, 800))
draw_grid.draw(screen, font_at, view)
pygame.image.save(screen, f"{out}-grid.png")
draw_grid.draw_shelf(screen, font_at, GridView(Grid(Library(games), 1, 12), chip="Update available"))
pygame.image.save(screen, f"{out}-shelf.png")
