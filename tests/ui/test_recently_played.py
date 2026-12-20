"""Property under test: the grid opens on what this user last played, newest
first, with everything else behind it in the catalog's order; A-Z is by title."""

from __future__ import annotations

import json

from gotg_ui import filters, played
from gotg_ui.browser import RECENT, TITLE, Browser
from gotg_ui.catalog import Game, Library

GAMES = [
    Game(id="usa.zelda", platform="n64", title="Zelda", handler="rom"),
    Game(id="jpn.mother", platform="snes", title="Mother 2", handler="rom"),
    Game(id="eur.mario", platform="n64", title="Mario", handler="rom"),
    Game(id="usa.banjo", platform="n64", title="Banjo", handler="rom"),
]


def browser():
    return Browser(Library(GAMES), per_page=10)


def titles(b):
    return [g.title for g in b.visible.games]


def answer(*rows, version=1):
    return json.dumps(
        {"version": version, "played": [{"platform": p, "id": i, "last_played": t, "plays": 1} for p, i, t in rows]}
    )


def test_the_clients_answer_is_a_time_per_game():
    text = answer(("n64", "usa.zelda", 200), ("snes", "jpn.mother", 100))
    assert played.parse(text) == {("n64", "usa.zelda"): 200, ("snes", "jpn.mother"): 100}


def test_no_answer_or_a_strange_one_is_no_history():
    assert played.parse(None) == {}
    assert played.parse("") == {}
    assert played.parse("not json") == {}
    assert played.parse(answer(("n64", "usa.zelda", 1), version=2)) == {}
    assert played.parse(json.dumps({"version": 1, "played": [{"platform": "n64", "id": "usa.x"}, 3]})) == {}


def test_recent_is_the_default_and_without_history_is_the_catalogs_order():
    b = browser()
    assert b.sort == RECENT
    assert titles(b) == ["Zelda", "Mother 2", "Mario", "Banjo"]


def test_played_games_come_first_newest_first_and_the_rest_keep_their_order():
    b = browser()
    b.set_played({("n64", "usa.banjo"): 300, ("snes", "jpn.mother"): 100, ("gba", "usa.gone"): 900})
    assert titles(b) == ["Banjo", "Mother 2", "Zelda", "Mario"]
    assert b.grid.game.title == "Banjo"


def test_history_landing_keeps_a_moved_cursor_on_its_game():
    b = browser()
    b.grid.select(3)
    assert b.grid.game.title == "Banjo"
    b.set_played({("n64", "eur.mario"): 50})
    assert titles(b)[0] == "Mario"
    assert b.grid.game.title == "Banjo"


def test_the_same_history_again_does_not_move_anything():
    b = browser()
    b.set_played({("n64", "eur.mario"): 50})
    b.grid.select(1)
    b.set_played({("n64", "eur.mario"): 50})
    assert b.grid.game.title == "Zelda"


def test_a_to_z_is_by_title_and_ignores_history():
    b = browser()
    b.set_played({("n64", "usa.zelda"): 50})
    b.set_sort(TITLE)
    assert titles(b) == ["Banjo", "Mario", "Mother 2", "Zelda"]
    assert "A-Z" in b.status
    b.set_sort(RECENT)
    assert titles(b)[0] == "Zelda"


def test_history_composes_with_the_filters():
    b = browser()
    b.set_played({("snes", "jpn.mother"): 900, ("n64", "eur.mario"): 50})
    b.set_platform("n64")
    assert titles(b) == ["Mario", "Zelda", "Banjo"]


def test_an_unknown_sort_is_refused():
    b = browser()
    b.set_sort("by colour")
    assert b.sort == RECENT


def test_the_panel_has_a_sort_row_that_clear_leaves_alone():
    b = browser()
    panel = filters.Filters(index=filters.ROWS.index(filters.SORT))
    panel.adjust(b, 1)
    assert b.sort == TITLE
    panel.press(b)
    assert panel.choice.options == (RECENT, TITLE) and panel.choice.value == TITLE
    panel.move(0)
    panel.choice.move(1)
    panel.choose(b)
    assert b.sort == RECENT
    b.set_sort(TITLE)
    filters.clear(b)
    assert b.sort == TITLE
    assert ("Sort", TITLE, True) in filters.rows_for(b, panel)
