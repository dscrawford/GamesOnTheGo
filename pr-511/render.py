"""Before/after of the picker's game menu for the star and chooser PR, drawn by the picker's own draw_menu."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
import pygame
sys.path.insert(0, sys.argv[1])  # src/ui of the checkout to draw
from gotg_ui.catalog import Game
from gotg_ui.draw_grid import draw_menu
from gotg_ui.menu import Menu
from gotg_ui.theme import BACKGROUND

pygame.init()
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
gta = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="Grand Theft Auto VI", handler="composite")
tile = pygame.Rect(30, 140, 180, 240)
W, H = 560, 520

def panel(title, menu, path, opened=False):
    s = pygame.Surface((W, H)); s.fill(BACKGROUND)
    pygame.draw.rect(s, (60, 60, 80), tile, border_radius=8)
    s.blit(font_at(22).render(gta.title[:18], True, (220, 220, 220)), (tile.x + 8, tile.y + 8))
    s.blit(font_at(30).render(title, True, (255, 255, 255)), (20, 20))
    if opened:
        menu.confirm()
    draw_menu(s, menu, [tile], font_at)
    pygame.image.save(s, path)

kw = dict(installed=True, variants=("larp", "vodka"), plain_runs=False, default_variant="vodka")
mode = sys.argv[2]
out = sys.argv[3]
if mode == "before":
    panel("Before: Mods: in the game menu", Menu(gta, 0, **kw), f"{out}/before-menu.png")
    panel("Before: the Mods list", Menu(gta, 0, **kw), f"{out}/before-mods.png", opened=True)
else:
    rooted = frozenset({"vodka"})
    panel("After: Mods: vodka starred", Menu(gta, 0, star="vodka", rooted=rooted, last_variant="vodka", **kw), f"{out}/after-menu.png")
    panel("After: the Mods list, Y stars", Menu(gta, 0, star="vodka", rooted=rooted, **kw), f"{out}/after-mods.png", opened=True)
    ch = Menu(gta, 0, rooted=rooted, download_bytes=None, choosing=True, **kw)
    panel("After: gotg play, no build: the chooser", ch, f"{out}/after-chooser.png")
    ch2 = Menu(gta, 0, rooted=rooted, choosing=True, **kw)
    panel("After: the chooser's Mods list", ch2, f"{out}/after-chooser-mods.png", opened=True)
