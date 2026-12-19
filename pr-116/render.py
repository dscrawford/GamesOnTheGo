"""Before/after of the picker's Start menu for PR #116, drawn by each tree's own draw_filters."""
import os, sys, json
os.environ["SDL_VIDEODRIVER"] = "dummy"
tree, out, title = sys.argv[1], sys.argv[2], sys.argv[3]
sys.path[:0] = [f"{tree}/src/ui", f"{tree}/src"]
import pygame
from gotg_ui import filters, draw_screens, streaming
from gotg_ui.browser import Browser
from gotg_ui.catalog import Game, Library

pygame.init()
screen = pygame.display.set_mode((1280, 800))
fonts = {}
def font_at(n):
    return fonts.setdefault(n, pygame.font.Font(None, n))
lib = Library([Game(id="usa.zelda", platform="n64", title="Zelda", handler="rom")])
browser = Browser(lib, per_page=10)
hosts = streaming.parse(open(f"{tree}/tests/ui/fixtures/stream-hosts.json").read())
seated = "P1 Steam Deck"
if hasattr(streaming, "StreamRow"):
    panel = filters.Filters.opened(None, streaming.StreamRow().heard(hosts), seated)
else:
    panel = filters.Filters.opened(None, seated)
panel.index = len(panel.rows) - 2 if hasattr(filters, "STREAM") else len(panel.rows) - 1
screen.fill((20, 20, 28))
draw_screens.draw_filters(screen, font_at, browser, panel)
f = font_at(34)
screen.blit(f.render(title, True, (255, 210, 90)), (24, 18))
legend = f"{len(panel.rows)} rows: " + ", ".join(filters.LABELS[r] for r in panel.rows)
screen.blit(font_at(22).render(legend, True, (200, 200, 200)), (24, 760))
pygame.image.save(screen, out)
print(out, legend)
