"""Render the picker's grid on a 1280x800 surface, searched for "banjo", the selection on a given id.

Usage: render.py <repo> <catalog.json> <out.png> <title> <selected id> [installed id ...]
"""

import os
import sys

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
repo, catalog_path, out, title, chosen, *installed_ids = sys.argv[1:]
sys.path[:0] = [os.path.join(repo, "src/ui"), os.path.join(repo, "src")]
os.environ["GOTG_UI_ENV"] = os.path.join(repo, "src/client/env")
os.environ["GOTG_STATE_DIR"] = "/workspace/viz/state"

import pygame  # noqa: E402

from gotg_ui import catalog, draw_grid  # noqa: E402
from gotg_ui.grid import Grid  # noqa: E402
from gotg_ui.gridview import GridView  # noqa: E402

pygame.init()
screen = pygame.Surface((1280, 800))
fonts = {}


def font_at(size):
    if size not in fonts:
        fonts[size] = pygame.font.Font(None, size)
    return fonts[size]


library = catalog.Library(catalog.load(catalog_path)).filter(search="banjo")
SHELF = os.environ.get("SHELF") == "1"
if SHELF:
    from gotg_ui.layout import SHELF_COLUMNS, SHELF_ROWS

    library = catalog.Library(library.games, SHELF_COLUMNS * SHELF_ROWS)
    state = Grid(library, SHELF_COLUMNS, SHELF_ROWS)
else:
    state = Grid(library)
state.select(next(i for i, g in enumerate(state.page) if g.id == chosen))
installed = {g.key for g in library.games if g.id in installed_ids}
fields = GridView.__dataclass_fields__
extra = {}
if "details" in fields:
    from gotg_ui import details

    extra["details"] = details.lines(state.game, state.game.key in installed)
view = GridView(state, None, "", installed, None, None, None, **extra)
(draw_grid.draw_shelf if SHELF else draw_grid.draw)(screen, font_at, view)

# The title and legend, above the picker frame.
band = 70
canvas = pygame.Surface((1280, 800 + band))
canvas.fill((255, 255, 255))
canvas.blit(font_at(34).render(title, True, (0, 0, 0)), (16, 10))
legend = f"1280x800{', shelf view' if SHELF else ''}, search \"banjo\", selection on n64/{chosen}; tiles have no art here (none fetched)"
canvas.blit(font_at(22).render(legend, True, (60, 60, 60)), (16, 42))
canvas.blit(screen, (0, band))
pygame.image.save(canvas, out)
print(out, [g.id for g in state.page])
