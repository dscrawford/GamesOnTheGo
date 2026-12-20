"""Render the picker's first page from a checkout: python render_picker.py <repo> <out.png> [played] [panel]."""

import os
import sys

os.environ["SDL_VIDEODRIVER"] = "dummy"
repo, out = sys.argv[1], sys.argv[2]
with_played = "played" in sys.argv[3:]
with_panel = "panel" in sys.argv[3:]
sys.path[:0] = [f"{repo}/src/ui", f"{repo}/src", "/workspace/GamesOnTheGo/tests/web"]

import pygame  # noqa: E402
from mock_server import PLAYED, games  # noqa: E402

from gotg_ui import draw_grid, draw_screens  # noqa: E402
from gotg_ui.browser import Browser  # noqa: E402
from gotg_ui.catalog import Game, Library  # noqa: E402
from gotg_ui.gridview import GridView  # noqa: E402
from gotg_ui.theme import WINDOW  # noqa: E402

pygame.init()
screen = pygame.Surface(WINDOW)
fonts = {}


def font_at(size):
    if size not in fonts:
        fonts[size] = pygame.font.Font(None, size)
    return fonts[size]


lib = Library([Game(g["id"], g["platform"], g["title"], g["handler"]) for g in games()])
b = Browser(lib)
if with_played:
    b.set_played({(p["platform"], p["id"]): p["last_played"] for p in PLAYED["admin"]})
draw_grid.draw(screen, font_at, GridView(state=b.grid, status=b.status))
if with_panel:
    from gotg_ui.filters import ROWS, Filters

    panel = Filters(index=ROWS.index("sort") if "sort" in ROWS else 0)
    draw_screens.draw_filters(screen, font_at, b, panel)
pygame.image.save(screen, out)
print(out, [g.title for g in b.visible.games[:3]])
