"""One game in many releases: the catalog stores which game each entry is, and a browser sees one."""

from __future__ import annotations

import json
import sqlite3

import pytest
from harness import serve

from gotg.catalog import CatalogStore
from gotg.service import catalog_query
from gotg.service.app import Config

CLIENT = "client-token"

# platform, id, title, release fields
GAMES = [
    ("n64", "usa.magical_tetris_challenge", "Magical Tetris Challenge", {"group": "magical_tetris_challenge"}),
    (
        "n64",
        "eur.defi_au_tetris_magique",
        "Defi Au Tetris Magique",
        {"group": "magical_tetris_challenge", "languages": "Fr,De"},
    ),
    ("n64", "usa.banjo_kazooie", "Banjo-Kazooie", {"group": "banjo_kazooie"}),
    ("n64", "usa.banjo_kazooie_rev1", "Banjo-Kazooie", {"group": "banjo_kazooie", "revision": "rev1"}),
    ("n64", "jpn.banjo_to_kazooie_no_daibouken", "Banjo To Kazooie No Daibouken", {"group": "banjo_kazooie"}),
    ("gba", "eur.metroid_fusion", "Metroid Fusion", {"group": "metroid_fusion", "languages": "En,Fr,De"}),
    ("gba", "jpn.metroid_fusion", "Metroid Fusion", {"group": "metroid_fusion"}),
    ("snes", "usa.super_metroid", "Super Metroid", {}),
]
NATIVE = frozenset({("n64", "usa.banjo_kazooie")})


def _payload(root, game_id, title, release):
    return {
        "handler": "single_file",
        "title": title,
        **release,
        "files": [
            {
                "name": f"{game_id}.bin",
                "path": str(root / f"{game_id}.bin"),
                "size_bytes": 1,
                "mtime": 1,
                "sha256": None,
            }
        ],
    }


@pytest.fixture
def catalog(tmp_path):
    root = tmp_path / "lib"
    root.mkdir()
    store = CatalogStore(db=tmp_path / "c.db", roots=[root])
    for platform, game_id, title, release in GAMES:
        store.upsert(platform, game_id, _payload(root, game_id, title, release))
    return store


def _by_id(games):
    return {g["id"]: g for g in games}


def test_the_store_keeps_release_fields_and_names_a_group_for_every_entry(catalog):
    games = _by_id(catalog.view()["games"])
    assert games["eur.defi_au_tetris_magique"]["group"] == "magical_tetris_challenge"
    assert games["eur.defi_au_tetris_magique"]["languages"] == "Fr,De"
    assert games["usa.banjo_kazooie_rev1"]["revision"] == "rev1"
    # An entry the indexer said nothing about is a group of its own, named by its id.
    assert games["usa.super_metroid"]["group"] == "super_metroid"
    # The indexer's view says what is stored, so a missing group reads as missing, not as the fallback.
    assert "group" not in _by_id(catalog.view(full=True)["games"])["usa.super_metroid"]


def test_an_older_database_gains_the_columns(tmp_path):
    root = tmp_path / "lib"
    root.mkdir()
    db = tmp_path / "old.db"
    with sqlite3.connect(db) as conn:
        conn.executescript(
            "CREATE TABLE entry (platform TEXT NOT NULL, id TEXT NOT NULL, handler TEXT NOT NULL,"
            " title TEXT NOT NULL, imported_at TEXT NOT NULL, seen_at TEXT NOT NULL, PRIMARY KEY (platform, id));"
            "INSERT INTO entry VALUES ('n64', 'usa.zelda', 'single_file', 'Zelda', '2026-01-01T00:00:00Z',"
            " '2026-01-01T00:00:00Z');"
        )
    store = CatalogStore(db=db, roots=[root])
    assert store.view()["games"][0]["group"] == "zelda"
    store.upsert(
        "n64", "usa.zelda", _payload(root, "usa.zelda", "Zelda", {"group": "zelda_oot", "revision": "rev2"}), force=True
    )
    assert store.view()["games"][0]["revision"] == "rev2"


@pytest.mark.parametrize(
    "field,value",
    [("group", "Has Caps"), ("group", "../x"), ("revision", "rev 1"), ("languages", "en,fr"), ("languages", 3)],
)
def test_release_fields_are_shaped_at_the_door(catalog, tmp_path, field, value):
    with pytest.raises(ValueError, match=field):
        catalog.upsert("n64", "usa.zelda", _payload(tmp_path / "lib", "usa.zelda", "Zelda", {field: value}))


def test_a_native_port_is_preferred_then_english_then_the_latest_revision(catalog):
    games = _by_id(catalog_query.annotate(catalog.view()["games"], NATIVE))
    preferred = {g["id"] for g in games.values() if g["preferred"]}
    assert preferred == {
        "usa.banjo_kazooie",  # native, over the later Rev 1
        "usa.magical_tetris_challenge",  # English, over the French and German release
        "eur.metroid_fusion",  # a European release with English, over Japan
        "usa.super_metroid",
    }
    # Without the port, Rev 1 wins.
    assert _by_id(catalog_query.annotate(catalog.view()["games"]))["usa.banjo_kazooie_rev1"]["preferred"]


def test_release_labels_name_region_languages_revision_port_and_a_different_title(catalog):
    games = _by_id(catalog_query.annotate(catalog.view()["games"], NATIVE))
    assert games["usa.banjo_kazooie"]["release"] == "USA · native"
    assert games["usa.banjo_kazooie_rev1"]["release"] == "USA · Rev 1"
    assert games["jpn.banjo_to_kazooie_no_daibouken"]["release"] == "Japan — Banjo To Kazooie No Daibouken"
    assert games["eur.metroid_fusion"]["release"] == "Europe (En,Fr,De)"
    assert games["eur.defi_au_tetris_magique"]["release"] == "Europe (Fr,De) — Defi Au Tetris Magique"


def test_a_grouped_page_is_one_row_per_game_found_by_any_release(catalog):
    games = catalog_query.annotate(catalog.view()["games"], NATIVE)
    page = catalog_query.select(games, {"group": ["1"], "sort": ["title"]})
    assert [g["id"] for g in page["games"]] == [
        "usa.banjo_kazooie",
        "usa.magical_tetris_challenge",
        "eur.metroid_fusion",
        "usa.super_metroid",
    ]
    banjo = page["games"][0]
    assert [r["id"] for r in banjo["releases"]] == [
        "usa.banjo_kazooie",
        "usa.banjo_kazooie_rev1",
        "jpn.banjo_to_kazooie_no_daibouken",
    ]
    assert not any(k.startswith("_") for k in banjo)

    found = catalog_query.select(games, {"group": ["1"], "q": ["defi"]})
    assert [g["id"] for g in found["games"]] == ["usa.magical_tetris_challenge"]
    japan = catalog_query.select(games, {"group": ["1"], "region": ["jpn"]})
    assert [g["id"] for g in japan["games"]] == ["usa.banjo_kazooie", "eur.metroid_fusion"]


def test_the_wire_carries_release_and_preferred(catalog):
    with serve(Config(token=CLIENT), None, catalog) as server:
        _, _, body = server.call("GET", "/catalog")
        games = _by_id(json.loads(body)["games"])
        assert games["usa.magical_tetris_challenge"]["preferred"] is True
        assert games["eur.defi_au_tetris_magique"]["preferred"] is False
        _, _, body = server.call("GET", "/catalog?group=1&q=fusion")
        (row,) = json.loads(body)["games"]
        assert [r["release"] for r in row["releases"]] == ["Europe (En,Fr,De)", "Japan"]
