"""Screenshot of the real picker grid (draw_grid.draw) with the mock server's games."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
from gotg_ui import draw_grid
from gotg_ui.catalog import Game, Library
from gotg_ui.grid import Grid
from gotg_ui.gridview import GridView
pygame.init()
screen = pygame.display.set_mode((1280, 800))
games = [Game(f"usa.game_{i:02}", "n64", f"USA Game {i:02}", "mupen") for i in range(63)]
red = pygame.Surface((600, 900)); red.fill((255, 0, 0))
art = {g.key: red for g in games[:7]}
grid = Grid(Library(games)); grid.selected = 2
fonts = {}
font_at = lambda s: fonts.setdefault(s, pygame.font.Font(None, s))
draw_grid.draw(screen, font_at, GridView(state=grid, art=art, installed={games[1].key}, chip="Update available"))
pygame.image.save(screen, sys.argv[1])
