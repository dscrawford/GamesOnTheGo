"""Before/after of Select on the grid, drawn by the picker's own draw() from the
live catalog. Run from the PR branch: PYTHONPATH=src/ui:src python render.py <catalog.json> <out-dir>."""

import os
import sys
import threading
import time

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
import pygame  # noqa: E402

from gotg_ui import refreshing, updates  # noqa: E402
from gotg_ui.browser import Browser  # noqa: E402
from gotg_ui.catalog import Library, load  # noqa: E402
from gotg_ui.draw_grid import draw  # noqa: E402
from gotg_ui.gridview import GridView  # noqa: E402
from gotg_ui.theme import WINDOW  # noqa: E402

catalog, out = sys.argv[1], sys.argv[2]
NEW = ("n64", "usa.mario_party_trinity")
everything = [g for g in load(catalog) if g.platform == "n64"]
before = Library([g for g in everything if g.key != NEW])
after = Library(everything)

pygame.init()
screen = pygame.Surface(WINDOW)
fonts = {}


def font_at(size):
    return fonts.setdefault(size, pygame.font.Font(None, size))


def frame(browser, chip, title, legend):
    draw(screen, font_at, GridView(browser.grid, None, browser.status, set(), {}, frozenset(), chip))
    w, h = screen.get_size()
    card = pygame.Surface((w, h + 110))
    card.fill((16, 16, 20))
    card.blit(screen, (0, 110))
    card.blit(font_at(52).render(title, True, (240, 240, 240)), (24, 18))
    card.blit(font_at(30).render(legend, True, (170, 170, 180)), (24, 70))
    return card


def browse(library):
    b = Browser(library)
    b.set_search("mario party")
    return b


class Client:
    def __init__(self):
        self.go = {"refresh": threading.Event(), "update": threading.Event()}

    def __call__(self, argv, timeout, env):
        self.go[argv[0]].wait(10)
        return 0


frames = []
b = browse(before)
frames.append(frame(b, None, "Before: Select pressed", f"No update offered, so nothing happens. {len(b.visible)} games; a restart is the only way to see a new one."))

# After: the real Refresh, its client held at each stage; the loop's words.
b = browse(before)
client = Client()
job = refreshing.Refresh(lambda: after, run=client)
frames.append(frame(b, refreshing.REFRESHING, "After, 1: Select pressed", "`gotg refresh --strict` runs on a worker; the grid still moves."))
client.go["refresh"].set()
while not job.catalog.done():
    time.sleep(0.01)
landed = job.landed()
titles = refreshing.added(b.library, landed.library)
b.set_library(landed.library)
frames.append(frame(b, refreshing.landed_words(landed, titles), "After, 2: the catalog landed", f"The grid reloaded in place: {len(b.visible)} games. `gotg update --check` runs next."))
client.go["update"].set()
while not job.done():
    time.sleep(0.01)
report = updates.Report(True, True, False, True, False, False, None, False, {})
words = refreshing.done_words(landed, titles, report) or updates.chip(report, None)
frames.append(frame(b, words, "After, 3: the check found an update", "The chip offers it; Select again takes it, as before."))

fw, fh = frames[0].get_size()
sheet = pygame.Surface((fw * 2 + 30, fh * 2 + 30))
sheet.fill((40, 40, 48))
for i, f in enumerate(frames):
    sheet.blit(f, ((i % 2) * (fw + 30), (i // 2) * (fh + 30)))
sheet = pygame.transform.smoothscale(sheet, (sheet.get_width() // 2, sheet.get_height() // 2))
pygame.image.save(sheet, os.path.join(out, "select-refresh.png"))
print("saved", sheet.get_size())
