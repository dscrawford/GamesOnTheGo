"""Property under test: GOTG's window under a game says what the game is doing,
and stops it only after B and then A on "Are you sure?"."""

from __future__ import annotations

import pytest

from gotg_ui.starting import ACK_SECONDS
from gotg_ui.staying import ASKING, GRACE_SECONDS, RUNNING, STARTING, STOPPING, Stay

# Monotonic clocks start at boot: a model that is right only near 0 is wrong.
NOW = 10_000.0


def stay(**kw) -> Stay:
    return Stay("A Game", NOW, **kw)


@pytest.mark.parametrize(
    ("word", "waited", "want"),
    [
        (None, 0.0, STARTING),
        ("preparing", 3600.0, STARTING),
        ("started", 0.0, RUNNING),
        (None, ACK_SECONDS, RUNNING),
    ],
)
def test_it_is_starting_until_the_client_says_started(word, waited, want):
    assert stay().heard(word).phase(NOW + waited) == want


def test_a_word_already_heard_is_not_lost_to_a_read_that_found_nothing():
    assert stay().heard("started").heard(None).phase(NOW) == RUNNING


def test_b_asks_and_only_a_on_the_question_stops():
    running = stay(word="started")
    asked = running.press("back", NOW)
    assert asked.phase(NOW) == ASKING
    assert "Are you sure?" in asked.words(NOW)[1]
    assert asked.press("back", NOW).phase(NOW) == RUNNING
    assert asked.press("move", NOW).phase(NOW) == ASKING
    stopping = asked.press("ok", NOW + 1)
    assert stopping.phase(NOW + 1) == STOPPING


@pytest.mark.parametrize("kind", ["ok", "move", "space", "none"])
def test_nothing_but_b_asks(kind):
    assert stay(word="started").press(kind, NOW).phase(NOW) == RUNNING


def test_a_game_still_starting_can_be_stopped_too():
    asked = stay(word="preparing").press("back", NOW)
    assert asked.press("ok", NOW).phase(NOW) == STOPPING


def test_a_stop_is_final_and_kills_only_after_the_grace():
    stopping = stay(word="started").press("back", NOW).press("ok", NOW)
    assert stopping.press("back", NOW).phase(NOW) == STOPPING
    assert not stopping.kill_due(NOW + GRACE_SECONDS - 0.1)
    assert stopping.kill_due(NOW + GRACE_SECONDS)
    assert not stay(word="started").kill_due(NOW + 3600)


def test_the_words_name_the_game():
    for state in (stay(), stay(word="started"), stay(asking=True), stay(stopping_since=NOW)):
        assert "A Game" in state.words(NOW)[0]
