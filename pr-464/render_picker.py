"""Before/after: the picker searching "banjo", and the menu on Banjo-Kazooie.

Run once per checkout: render.py <repo> <out.png> <before|after>. Rows are the
catalog's real n64 Banjo entries; groups and labels come from the checkout's own
indexer (clones.group_key) and service (catalog_query.annotate)."""
import os, sys
os.environ["SDL_VIDEODRIVER"] = "dummy"
repo, out, side = sys.argv[1:4]
sys.path[:0] = [f"{repo}/src/ui", f"{repo}/src"]
os.environ["GOTG_UI_ENV"] = f"{repo}/src/client/env"
from pathlib import Path
import pygame
from gotg_ui.catalog import Game, Library
from gotg_ui.browser import Browser
from gotg_ui.draw_grid import draw_menu
from gotg_ui.menu import Menu
from gotg_ui.variants import describe, listed, plain_and_default

NAMES = {
    "usa.banjo_kazooie": ("Banjo-kazooie", "Banjo-Kazooie (USA).z64"),
    "usa.banjo_kazooie_rev1": ("Banjo-kazooie", "Banjo-Kazooie (USA) (Rev 1).z64"),
    "jpn.banjo_to_kazooie_no_daibouken": ("Banjo To Kazooie No Daibouken", "Banjo to Kazooie no Daibouken (Japan).z64"),
    "usa.banjo_tooie": ("Banjo-tooie", "Banjo-Tooie (USA).z64"),
    "jpn.banjo_to_kazooie_no_daibouken_2": ("Banjo To Kazooie No Daibouken 2", "Banjo to Kazooie no Daibouken 2 (Japan).z64"),
}
rows = [{"platform": "n64", "id": i, "title": t, "handler": "single_file", "files": []} for i, (t, _) in NAMES.items()]
if side == "after":
    from gotg.indexer.clones import group_key
    from gotg.indexer.slugify import parse
    from gotg.ports import native_ids
    from gotg.service.catalog_query import annotate
    for r in rows:
        name = NAMES[r["id"]][1]
        r["group"], r["revision"] = group_key("n64", name, parse(name).slug), parse(name).revision
    rows = annotate(rows, native_ids(Path(repo) / "src/client/env/games"))
    games = [Game(id=r["id"], platform="n64", title=r["title"], handler="single_file", group=r["group"],
                  release=r["release"], rank=r["release_rank"]) for r in rows]
else:
    games = [Game(id=r["id"], platform="n64", title=r["title"], handler="single_file") for r in rows]

pygame.init()
fonts = {}
font_at = lambda n: fonts.setdefault(n, pygame.font.Font(None, n))
browser = Browser(Library(games))
browser.set_search("banjo")
tiles = browser.visible.games

W, H = 760, 600
pane = pygame.Surface((W, H)); pane.fill((18, 18, 24))
title = f"Before: {len(tiles)} tiles, one per release" if side == "before" else f"After: {len(tiles)} tiles, one per game"
pane.blit(font_at(34).render(title, True, (255, 255, 255)), (20, 18))
pane.blit(font_at(22).render('the picker searching "banjo" (n64)', True, (170, 170, 190)), (20, 52))
rects = []
for i, g in enumerate(tiles):
    r = pygame.Rect(20 + i * 146, 90, 136, 180)
    rects.append(r)
    pygame.draw.rect(pane, (60, 60, 80), r, border_radius=8)
    words, line, y = g.title.split(), "", r.y + 10
    for w in words + [None]:
        if w is None or font_at(22).size(f"{line} {w}")[0] > 120:
            pane.blit(font_at(22).render(line.strip(), True, (230, 230, 230)), (r.x + 8, y)); y += 20; line = ""
        if w: line += f" {w}"
    pane.blit(font_at(20).render(g.id.split(".")[0], True, (160, 160, 180)), (r.x + 8, r.bottom - 22))
    if getattr(g, "releases", ()):
        pane.blit(font_at(20).render(f"{len(g.releases)} releases", True, (120, 220, 140)), (r.x + 8, r.bottom - 42))

g = tiles[0]
variants, _ = listed(g)
plain, default = plain_and_default(g, variants)
kw = {"releases": g.releases} if side == "after" else {}
m = Menu(g, 0, False, variants, plain_runs=plain, default_variant=default, shown=describe(g, variants), **kw)
if side == "after":
    m.confirm()  # open Release
menu_tile = pygame.Rect(20, 300, 136, 180)
pygame.draw.rect(pane, (60, 60, 80), menu_tile, border_radius=8)
pane.blit(font_at(22).render(g.title, True, (230, 230, 230)), (menu_tile.x + 8, menu_tile.y + 10))
draw_menu(pane, m, [menu_tile], font_at)
legend = ("Each release is its own tile; the menu has no other release" if side == "before"
          else "One tile; its menu's Release row lists the three, native first")
pane.blit(font_at(24).render(legend, True, (230, 110, 100) if side == "before" else (120, 220, 140)), (20, H - 36))
pygame.image.save(pane, out)
