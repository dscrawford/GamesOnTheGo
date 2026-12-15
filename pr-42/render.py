"""Before/after of the Start panel, drawn by the picker's own draw_filters."""
import os, sys, json, pathlib
os.environ["SDL_VIDEODRIVER"] = "dummy"
root, out, mode = sys.argv[1:4]
sys.path.insert(0, f"{root}/src/ui")
import pygame
pygame.init()
from gotg_ui import filters
from gotg_ui.draw_screens import draw_filters
from gotg_ui.browser import Browser
from gotg_ui.catalog import Game, Library
screen = pygame.display.set_mode((1280, 800))
fonts = {}
font_at = lambda n: fonts.setdefault(n, pygame.font.Font(None, n))
browser = Browser(Library([Game(id="usa.zelda", platform="n64", title="Zelda", handler="rom")]), per_page=10)
screen.fill((0, 0, 0))
if mode == "before":
    panel = filters.Filters.opened(None)
else:
    from gotg_ui import streaming
    fixture = pathlib.Path(root, "tests/ui/fixtures/stream-hosts.json").read_text()
    players = [{"player": 1, "name": "Steam Deck", "node": "x"}, {"player": 2, "name": "Xbox 360 Controller", "node": "y"}]
    panel = filters.Filters.opened(None, streaming.StreamRow().heard(streaming.parse(fixture)), streaming.who(players))
    panel.move(-2)
    if mode == "list":
        panel.press(browser)
draw_filters(screen, font_at, browser, panel)
pygame.image.save(screen, out)
