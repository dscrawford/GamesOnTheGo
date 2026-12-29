"""Composite entries: published only when this run found every game they are made from."""

import pytest

from gotg.contract import HANDLER_COMPOSITE
from gotg.indexer import composites
from gotg.indexer.composites import Composite, CompositesError


class FakeAPI:
    def __init__(self):
        self.puts = []

    def put(self, platform, game_id, payload):
        self.puts.append((platform, game_id, payload))
        return payload


class FakePublisher:
    def __init__(self, rows=None, found=()):
        self.api = FakeAPI()
        self.rows = dict(rows or {})
        self.published_this_run = set(found)
        self.unchanged = set()


PARTY = Composite("n64", "usa.party", "Party", (("n64", "usa.one"), ("n64", "usa.two")))


def test_the_shipped_file_loads_and_names_trinity():
    found = {(c.platform, c.entry_id): c for c in composites.load()}
    trinity = found[("n64", "usa.mario_party_trinity")]
    assert trinity.requires == (
        ("n64", "usa.mario_party"),
        ("n64", "usa.mario_party_2"),
        ("n64", "usa.mario_party_3"),
    )


def test_a_composite_whose_games_were_all_found_is_put_with_no_files():
    publisher = FakePublisher(found={("n64", "usa.one"), ("n64", "usa.two")})
    assert composites.publish(publisher, [PARTY]) == (1, 0)
    assert publisher.api.puts == [("n64", "usa.party", {"handler": HANDLER_COMPOSITE, "title": "Party", "files": []})]


def test_a_composite_missing_a_game_is_not_put_nor_seen():
    publisher = FakePublisher(found={("n64", "usa.one")})
    assert composites.publish(publisher, [PARTY]) == (0, 0)
    assert publisher.api.puts == []
    assert ("n64", "usa.party") not in publisher.unchanged


def test_a_game_still_stored_but_not_found_this_run_does_not_count():
    rows = {("n64", "usa.one"): {}, ("n64", "usa.two"): {}}
    publisher = FakePublisher(rows=rows, found={("n64", "usa.one")})
    assert composites.publish(publisher, [PARTY]) == (0, 0)


def test_an_unchanged_composite_is_only_marked_seen():
    stored = {"platform": "n64", "id": "usa.party", **PARTY.payload}
    publisher = FakePublisher(rows={("n64", "usa.party"): stored}, found={("n64", "usa.one"), ("n64", "usa.two")})
    assert composites.publish(publisher, [PARTY]) == (0, 0)
    assert publisher.api.puts == []
    assert ("n64", "usa.party") in publisher.unchanged


@pytest.mark.parametrize(
    "text",
    [
        "n64/usa.party: {title: Party}",
        "n64/usa.party: {requires: [n64/usa.one]}",
        "party: {title: Party, requires: [n64/usa.one]}",
        "n64/usa.party: {title: Party, requires: [usa.one]}",
    ],
)
def test_a_malformed_file_is_refused(tmp_path, text):
    path = tmp_path / "composites.yaml"
    path.write_text(text)
    with pytest.raises(CompositesError):
        composites.load(path)
