"""Before/after of opening a game's menu, drawn by the picker's own draw_menu.

argv: <gotg_ui src dir> <out png> <before|after> <timings file>
"""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
sys.path.insert(0, sys.argv[1])
import pygame
pygame.init()
from gotg_ui import draw_grid
from gotg_ui.catalog import Game
from gotg_ui.draw_grid import draw_menu
from gotg_ui.layout import grid
from gotg_ui.menu import Menu
from gotg_ui.streaming import Chooser
from gotg_ui.theme import BACKGROUND, TEXT, TEXT_DIM, TILE, TILE_SELECTED

mode, timings = sys.argv[3], dict(l.split("=", 1) for l in open(sys.argv[4]).read().split())
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
W, H = 1280, 800
g = Game(id="world.legend_of_zelda_tears_of_the_kingdom", platform="switch",
         title="The Legend of Zelda: Tears of the Kingdom", handler="switch")
ENV = os.path.join(sys.argv[1], "..", "client", "env", "games", "switch")
VARIANTS = tuple(sorted(f[len(g.id) + 1:-4] for f in os.listdir(ENV) if f.startswith(g.id + ".") and f.endswith(".nix")))
def backdrop():
    s = pygame.Surface((W, H)); s.fill(BACKGROUND)
    for i, r in enumerate(grid(W, H)):
        pygame.draw.rect(s, TILE_SELECTED if i == 1 else TILE, r, border_radius=8)
    return s
def frame(title, legend, menu=None, now=None):
    s = backdrop()
    if menu is not None:
        if now is not None:
            draw_grid.time.monotonic = lambda: now
        draw_menu(s, menu, grid(W, H), font_at)
    out = pygame.Surface((W, 480)); out.fill(BACKGROUND)
    out.blit(s, (0, 0), (0, 0, W, 400))
    out.blit(font_at(40).render(title, True, TEXT), (24, 405))
    out.blit(font_at(28).render(legend, True, TEXT_DIM), (24, 445))
    return out
panels = []
if mode == "before":
    m = Menu(g, 1, variants=VARIANTS, versions=("1.2.1", "1.1.0"))
    panels.append(frame("Before, +16 ms: A pressed, nothing yet",
                        f"The loop is blocked on gotg complete disabled + versions ({timings['before_first']} ms)."))
    panels.append(frame(f"Before, +{timings['before_first']} ms: the menu appears",
                        f"Every later open of this game waits {timings['before_again']} ms too (disabled is never cached).", m))
else:
    m = Menu(g, 1, variants=VARIANTS, checking_mods=True)
    panels.append(frame("After, +16 ms: the menu is open",
                        f"Built in {timings['after_open']} ms from the disk; the Mods row spins while the client checks.",
                        m, 10_000.3))
    m.variants_heard(g.key, frozenset())
    m.versions_heard(g.key, ("1.2.1", "1.1.0"))
    panels.append(frame(f"After, +{timings['after_settled']} ms: the answers landed",
                        "Mods checked (none ruled out here), Version row added; the cursor stayed on its row.", m))
    s = Menu(g, 1, variants=VARIANTS, streamable=True)
    s.select(s.actions.index(("Stream", "stream"))); s.confirm()
    panels.append(frame("After: Stream chooser while it asks",
                        "The Asking row spins until gotg stream hosts --game answers (up to 10 s).", s, 10_000.55))
PH = 480
out = pygame.Surface((W, PH * len(panels) + 6 * (len(panels) - 1))); out.fill((0, 0, 0))
for i, p in enumerate(panels):
    out.blit(p, (0, i * (PH + 6)))
pygame.image.save(out, sys.argv[2])
