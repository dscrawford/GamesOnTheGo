"""Stream chooser and chip for an uninstalled game, drawn by the picker's own
draw_menu/draw_chip from the given checkout. Usage: render.py <src> <mode> <out>
modes: chooser (desktop lacks the game), installing (an install under way), chip-<n>."""
import json, os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
src, mode, out = sys.argv[1:4]
sys.path[:0] = [os.path.join(src, "src/ui"), os.path.join(src, "src")]
import pygame
from gotg_ui import streaming
from gotg_ui.catalog import Game
from gotg_ui.draw_grid import draw_chip, draw_menu
from gotg_ui.layout import grid
from gotg_ui.menu import Menu
from gotg_ui.theme import BACKGROUND, TEXT, TILE, WINDOW

pygame.init()
screen = pygame.Surface(WINDOW)
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
game = Game(id="usa.zelda", platform="n64", title="Zelda: Ocarina of Time", handler="single_file")
data = json.load(open(os.path.join(src, "tests/ui/fixtures/stream-hosts-v2-game.json")))
for h in data["hosts"]:
    if h["name"] == "desktop":
        h["game"]["installed"] = False
machines = streaming.parse_game(json.dumps(data))
menu = Menu(game, 0, installed=True, streamable=True)
screen.fill(BACKGROUND)
tiles = grid(*WINDOW)
t = tiles[0]
pygame.draw.rect(screen, TILE, (t.x, t.y, t.width, t.height), border_radius=8)
screen.blit(font_at(22).render(game.title[:18], True, TEXT), (t.x + 10, t.y + t.height - 30))
if mode.startswith("chip"):
    from gotg_ui.stream_install import HostInstall
    h = HostInstall("desktop", "n64/usa.zelda", "Zelda").posted("0123456789abcdef", 0)
    steps = {"chip-1": h,
             "chip-2": h.heard({"state": "claimed", "reason": "downloading 45% · 1.2 GB of 2.6 GB"}, 1),
             "chip-3": h.heard({"state": "claimed", "reason": "building the emulator · 3 of 12"}, 1),
             "chip-4": h.heard({"state": "ended", "reason": "installed on desktop"}, 1),
             "chip-5": h.heard({"state": "refused", "reason": "desktop does not install on request yet"}, 1)}
    draw_chip(screen, font_at, steps[mode].words(2))
else:
    menu.select([v for _, v in menu.actions].index("stream"))
    menu.confirm()
    if mode == "installing":
        chooser = streaming.Chooser("n64/usa.zelda").heard(machines, installing={"desktop": "downloading 45%"})
    else:
        chooser = streaming.Chooser("n64/usa.zelda").heard(machines)
    menu.heard(chooser)
    draw_menu(screen, menu, tiles, font_at)
pygame.image.save(screen, out)
