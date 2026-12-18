"""Render the picker's machines screen from the PR branch's real draw code."""
import json, os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
repo = sys.argv[1]; out = sys.argv[2]
sys.path[:0] = [os.path.join(repo, "src/ui"), os.path.join(repo, "src")]
import pygame
from gotg_ui.draw_screens import draw_machines
from gotg_ui.machines import Offer, parse
from gotg_ui.theme import WINDOW

HERE, OLD = "3f9c2a1" + "0" * 33, "8be41d7" + "0" * 33
def rec(name, rev, status, **kw):
    return {"name": name, "rev": rev, "status": status, "self": False, "managed": False, "wanted": False, **kw}
listing = {"version": 1, "here": HERE, "now": 0, "update_others": "ask", "machines": [
    rec("daniel-desktop", HERE, "current", self=True),
    rec("daniel-deck", OLD, "behind"),
    rec("daniel-laptop", OLD, "behind"),
    rec("gpu-node", OLD, "moves with its image", managed=True),
]}
pygame.init()
screen = pygame.Surface(WINDOW)
fonts = {}
def font_at(size):
    if size not in fonts:
        fonts[size] = pygame.font.Font(None, size)
    return fonts[size]
offer = Offer.after_update(parse(json.dumps(listing)))
step = sys.argv[3] if len(sys.argv) > 3 else "ask"
if step == "after":
    offer, _ = offer.yes()
    offer = offer.no()
    listing["machines"][1].update(status="waiting: in a game", wanted=True)
    offer = offer.heard(parse(json.dumps(listing)))
draw_machines(screen, font_at, offer)
pygame.image.save(screen, out)
print(out, WINDOW)
