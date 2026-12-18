"""The picker's grid, and the hint B leaves on it, drawn by its own code (SDL dummy)."""

import os
import sys

os.environ["SDL_VIDEODRIVER"] = "dummy"
sys.path.insert(0, sys.argv[1])

import pygame  # noqa: E402

from gotg_ui import draw_grid  # noqa: E402
from gotg_ui.catalog import Game, Library  # noqa: E402
from gotg_ui.grid import Grid  # noqa: E402
from gotg_ui.gridview import GridView  # noqa: E402

titles = ["Super Mario 64", "The Legend of Zelda", "Mario Kart 64", "Donkey Kong 64", "Paper Mario",
          "Star Fox 64", "F-Zero X", "Banjo-Kazooie", "GoldenEye 007", "Kirby 64"]
games = [Game(id=f"usa.g{i}", platform="n64", title=t, handler="single_file") for i, t in enumerate(titles)]
pygame.init()
screen = pygame.display.set_mode((1280, 800))
fonts = {}


def font_at(size):
    if size not in fonts:
        fonts[size] = pygame.font.Font(None, size)
    return fonts[size]


draw_grid.draw(screen, font_at, GridView(Grid(Library(games))))
progress = float(sys.argv[3])
if progress >= 0 and hasattr(draw_grid, "draw_leaving"):
    draw_grid.draw_leaving(screen, font_at, progress)
pygame.image.save(screen, sys.argv[2])
