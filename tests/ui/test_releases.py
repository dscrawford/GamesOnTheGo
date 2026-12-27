"""A game in several releases is one tile, and its menu offers the others."""

from __future__ import annotations

import json

from gotg_ui.browser import INSTALLED, Browser
from gotg_ui.catalog import Game, Library, grouped, load
from gotg_ui.menu import BACK, RELEASES, Menu


def release(id, rank, title="Banjo", group="banjo", label=""):
    return Game(id=id, platform="n64", title=title, handler="single_file", group=group, release=label, rank=rank)


BANJO = [
    release("jpn.banjo_to_kazooie", 2, "Banjo To Kazooie", label="Japan — Banjo To Kazooie"),
    release("usa.banjo", 0, label="USA · native"),
    release("usa.banjo_rev1", 1, label="USA · Rev 1"),
]
ZELDA = Game(id="usa.zelda", platform="n64", title="Zelda", handler="single_file")
GAMES = [*BANJO, ZELDA]


def test_the_cache_carries_each_releases_group_label_and_rank(tmp_path):
    cache = tmp_path / "manifest.json"
    row = {"platform": "n64", "handler": "single_file", "group": "banjo", "release": "USA · Rev 1", "release_rank": 1}
    cache.write_text(json.dumps({"version": 2, "games": [{"id": "usa.banjo_rev1", "title": "Banjo", **row}]}))
    (game,) = load(cache)
    assert (game.group, game.release, game.rank) == ("banjo", "USA · Rev 1", 1)


def test_one_tile_per_game_led_by_the_best_release():
    tiles = grouped(GAMES)
    assert [g.id for g in tiles] == ["usa.banjo", "usa.zelda"]
    assert [g.id for g in tiles[0].releases] == ["usa.banjo", "usa.banjo_rev1", "jpn.banjo_to_kazooie"]
    assert tiles[1].releases == ()


def test_the_release_last_played_or_here_leads_the_tile():
    browser = Browser(Library(GAMES), installed={("n64", "usa.banjo_rev1")})
    assert browser.visible.games[0].id == "usa.banjo_rev1"
    browser.set_played({("n64", "jpn.banjo_to_kazooie"): 5})
    assert browser.visible.games[0].id == "jpn.banjo_to_kazooie"


def test_search_region_and_presence_find_a_game_by_any_release():
    browser = Browser(Library(GAMES), installed={("n64", "jpn.banjo_to_kazooie")})
    browser.set_search("kazooie")
    assert [g.group_key for g in browser.visible.games] == [("n64", "banjo")]
    browser.set_search("")
    browser.set_region("jpn")
    assert [g.group_key for g in browser.visible.games] == [("n64", "banjo")]
    browser.set_region("all")
    browser.set_presence(INSTALLED)
    assert [g.id for g in browser.visible.games] == ["jpn.banjo_to_kazooie"]


def test_the_menu_offers_the_releases_and_choosing_one_names_it_with_the_rest():
    tile = grouped(GAMES)[0]
    menu = Menu(tile, 0, releases=tile.releases)
    assert menu.actions[0] == ("Release: USA · native", RELEASES)
    assert menu.confirm() is None
    assert [label for label, _ in menu.actions] == ["Back", "USA · native", "USA · Rev 1", "Japan — Banjo To Kazooie"]
    assert menu.selected == 1  # on the release the menu is open on
    menu.move(2)
    verb = menu.confirm()
    picked = menu.picked_release(verb)
    assert picked.id == "jpn.banjo_to_kazooie"
    assert [g.id for g in picked.releases] == [g.id for g in tile.releases]


def test_a_game_in_one_release_has_no_release_row_and_back_leaves_the_list():
    assert all(verb != RELEASES for _, verb in Menu(ZELDA, 0).actions)
    tile = grouped(GAMES)[0]
    menu = Menu(tile, 0, releases=tile.releases)
    menu.confirm()
    menu.selected = 0
    assert menu.action == BACK and menu.confirm() is None and menu.expanded is None
    assert menu.picked_release("play") is None
