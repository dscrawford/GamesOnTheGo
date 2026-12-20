"""The library page opens on what this user last played; A-Z is by title."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

STATIC = Path(__file__).resolve().parents[2] / "src/gotg/service/static"

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")

GAMES = [
    {"platform": "n64", "id": "usa.zelda", "title": "Zelda"},
    {"platform": "snes", "id": "jpn.mother", "title": "Mother 2"},
    {"platform": "n64", "id": "eur.mario", "title": "Mario"},
    {"platform": "n64", "id": "usa.banjo", "title": "Banjo"},
]


def order(sort: str, played: list[dict]) -> list[str]:
    script = (
        f"import * as m from {json.dumps(str(STATIC / 'js/model.js'))};"
        f"console.log(JSON.stringify(m.sorted({json.dumps(GAMES)}, {json.dumps(sort)}, {json.dumps(played)})"
        ".map((g) => g.title)));"
    )
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def test_played_games_lead_newest_first_and_the_rest_keep_the_catalogs_order():
    played = [
        {"platform": "n64", "id": "usa.banjo", "last_played": 300},
        {"platform": "snes", "id": "jpn.mother", "last_played": 100},
        {"platform": "gba", "id": "usa.gone", "last_played": 900},
    ]
    assert order("recent", played) == ["Banjo", "Mother 2", "Zelda", "Mario"]


def test_no_history_is_the_catalogs_order():
    assert order("recent", []) == ["Zelda", "Mother 2", "Mario", "Banjo"]


def test_a_to_z_is_by_title_whatever_was_played():
    assert order("title", [{"platform": "n64", "id": "usa.zelda", "last_played": 1}]) == [
        "Banjo", "Mario", "Mother 2", "Zelda",
    ]  # fmt: skip


def test_the_library_opens_on_recent_and_offers_the_other_order():
    browse = (STATIC / "js/views/browse.js").read_text()
    assert "api.played()" in browse and "model.sorted(" in browse
    assert 'sort in model.SORTS ? sort : "recent"' in browse
