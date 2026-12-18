"""After an update: which of your machines are offered, and the questions, one at a time."""

from __future__ import annotations

import json

from gotg_ui import machines
from gotg_ui.machines import Offer, parse

HERE = "b" * 40
OLD = "a" * 40


def record(name, rev=OLD, status="behind", is_self=False, managed=False, wanted=False):
    return {"name": name, "rev": rev, "status": status, "self": is_self, "managed": managed, "wanted": wanted}


def listing(*items, here=HERE, **extra):
    return json.dumps({"version": 1, "here": here, "now": 0, "machines": list(items), **extra})


def test_only_your_own_others_on_another_revision_are_offered():
    heard = parse(
        listing(
            record("desk", HERE, "current", is_self=True),
            record("deck"),
            record("laptop", HERE, "current"),
            record("pod", status="moves with its image", managed=True),
            record("htpc", "", "no library pin"),
            record("tv", status="asked", wanted=True),
        )
    )
    assert [m.name for m in heard.behind] == ["deck"]


def test_the_questions_go_one_at_a_time_and_say_each_machine():
    offer = Offer.after_update(parse(listing(record("deck"), record("laptop"))))
    assert offer.question == "Update deck too?"
    offer, asked = offer.yes()
    assert asked == ("deck",) and offer.question == "Update laptop too?"
    offer = offer.no()
    assert offer.done and offer.question is None and offer.asked == ("deck",)
    assert offer.yes() == (offer, ())


def test_all_asks_every_one_left_without_another_question():
    offer = Offer.after_update(parse(listing(record("deck"), record("laptop"), record("tv"))))
    offer = offer.no()
    offer, asked = offer.all()
    assert asked == ("laptop", "tv") and offer.done


def test_nothing_to_offer_is_no_screen():
    assert Offer.after_update(None) is None
    assert Offer.after_update(parse(listing(record("deck", HERE, "current")))) is None
    assert Offer.after_update(parse(listing(record("deck"), update_others="never"))) is None
    # `always`: the client asked them all already.
    assert Offer.after_update(parse(listing(record("deck"), update_others="always"))) is None


def test_the_rows_are_the_others_with_the_one_asked_about_marked():
    offer = Offer.after_update(
        parse(listing(record("desk", HERE, "current", is_self=True), record("deck"), record("pod", managed=True)))
    )
    assert offer.rows() == [("deck", "aaaaaaa", "behind", True), ("pod", "aaaaaaa", "behind", False)]


def test_a_fresher_list_changes_the_words_and_not_the_questions():
    offer = Offer.after_update(parse(listing(record("deck"), record("laptop"))))
    offer, _ = offer.yes()
    later = offer.heard(parse(listing(record("deck", status="waiting: in a game", wanted=True), record("laptop"))))
    assert later.queue == ("laptop",)
    assert later.rows()[0] == ("deck", "aaaaaaa", "waiting: in a game", False)
    assert offer.heard(None) is offer


def test_garbage_and_other_versions_are_nothing():
    assert parse(None) is None
    assert parse("") is None
    assert parse("not json") is None
    assert parse(json.dumps({"version": 2, "here": HERE, "machines": []})) is None
    assert parse(json.dumps({"version": 1, "machines": []})) is None
    bad = parse(listing(record("deck"), {"name": "x"}, record("tv", rev=3), "oops"))
    assert [m.name for m in bad.machines] == ["deck"]
    assert parse(listing(update_others="sometimes")).update_others == "ask"


def test_ask_and_request_go_through_the_client(monkeypatch):
    calls = []

    def fake(argv, timeout):
        calls.append(argv)
        return listing(record("deck")) if argv == ["machines", "--json"] else ""

    monkeypatch.setattr(machines.client, "ask", fake)
    assert [m.name for m in machines.ask().machines] == ["deck"]
    machines.request(("deck", "tv"))
    assert calls == [["machines", "--json"], ["machines", "ask", "deck"], ["machines", "ask", "tv"]]
