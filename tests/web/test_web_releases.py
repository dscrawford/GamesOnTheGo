"""The library shows a game once, whatever releases of it the catalog has; its page offers the others."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

STATIC = Path(__file__).resolve().parents[2] / "src/gotg/service/static"

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")

GAMES = [
    {"platform": "n64", "id": "jpn.banjo_to_kazooie", "title": "Banjo To Kazooie", "group": "banjo", "release_rank": 2},
    {"platform": "n64", "id": "usa.banjo", "title": "Banjo", "group": "banjo", "release_rank": 0},
    {"platform": "n64", "id": "usa.banjo_rev1", "title": "Banjo", "group": "banjo", "release_rank": 1},
    {"platform": "n64", "id": "usa.zelda", "title": "Zelda", "group": "zelda", "release_rank": 0},
    {"platform": "gb", "id": "usa.banjo", "title": "Banjo GB", "group": "banjo", "release_rank": 0},
]


def run(expr: str) -> object:
    script = (
        f"import * as m from {json.dumps(str(STATIC / 'js/model.js'))};"
        f"const games = {json.dumps(GAMES)};"
        f"console.log(JSON.stringify({expr}));"
    )
    done = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(done.stdout)


def test_one_tile_per_game_on_each_platform_led_by_the_preferred_release():
    assert run("m.grouped(games).map((g) => [g.platform, g.id, (g.releases ?? []).length])") == [
        ["n64", "usa.banjo", 3],
        ["n64", "usa.zelda", 0],
        ["gb", "usa.banjo", 0],
    ]


def test_the_release_last_played_leads_its_tile_and_its_game_sorts_as_played():
    played = [{"platform": "n64", "id": "jpn.banjo_to_kazooie", "last_played": 5}]
    expr = f"m.sorted(m.grouped(games, {json.dumps(played)}), 'recent', {json.dumps(played)}).map((g) => g.id)"
    assert run(expr) == ["jpn.banjo_to_kazooie", "usa.zelda", "usa.banjo"]


def test_search_and_region_find_a_game_by_any_release():
    assert run("m.filter(m.grouped(games), { search: 'kazooie' }).map((g) => g.id)") == ["usa.banjo"]
    assert run("m.filter(m.grouped(games), { region: 'jpn' }).map((g) => g.platform + '/' + g.id)") == ["n64/usa.banjo"]


def test_a_games_releases_in_the_order_the_service_ranks_them():
    assert run("m.releasesOf(games, games[0]).map((g) => g.id)") == [
        "usa.banjo",
        "usa.banjo_rev1",
        "jpn.banjo_to_kazooie",
    ]


def test_the_page_offers_the_releases_and_each_is_its_own_page():
    detail = (STATIC / "js/views/detail.js").read_text()
    assert "releaseRow(releasesOf(games, game), game)" in detail
    assert "location.hash = `#/game/" in detail
