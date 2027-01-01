"""Property under test: GOTG's window under a game says what the game is doing,
and stops it only after B and then A on "Are you sure?"."""

from __future__ import annotations

import pytest

from gotg_ui import buttons, intents
from gotg_ui.starting import ACK_SECONDS
from gotg_ui.staying import ASKING, GRACE_SECONDS, RUNNING, STARTING, STOPPING, STUCK_SECONDS, Stay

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


@pytest.mark.parametrize("button", [buttons.BACK, buttons.START, buttons.X, buttons.Y])
def test_select_and_the_grid_buttons_do_nothing_under_a_game(button):
    """Select refreshes the catalog on the grid; under a game it must not ask or stop."""
    kind = intents.intent(button=button).kind
    asked = stay(word="started").press("back", NOW)
    assert stay(word="started").press(kind, NOW).phase(NOW) == RUNNING
    assert asked.press(kind, NOW).phase(NOW) == ASKING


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


def test_while_starting_the_window_listens_when_it_has_the_focus():
    assert stay().listens(True, NOW)
    assert not stay().listens(False, NOW)


def test_once_the_game_is_up_it_listens_only_after_the_focus_left_and_came_back():
    up = stay(word="started").focus(True, NOW)
    assert not up.listens(True, NOW), "a compositor that never moved the focus"
    away = up.focus(False, NOW)
    assert not away.listens(False, NOW)
    assert away.focus(True, NOW).listens(True, NOW)


def test_a_window_that_had_no_focus_yet_has_not_lost_it():
    late = stay(word="started").focus(False, NOW).focus(True, NOW)
    assert not late.listens(True, NOW)


def test_an_old_client_that_never_says_is_up_after_the_wait():
    assert not stay().focus(True, NOW).listens(True, NOW + ACK_SECONDS)


def test_a_game_that_never_took_the_focus_is_stuck_after_a_moment():
    up = stay(word="started").focus(True, NOW)
    assert not up.stuck(True, NOW + STUCK_SECONDS - 0.1)
    assert up.stuck(True, NOW + STUCK_SECONDS)
    assert not up.focus(False, NOW + 1).stuck(True, NOW + 60), "the game took it once: not stuck"


def test_nothing_is_stuck_while_the_game_is_starting():
    assert not stay(word="preparing").focus(True, NOW).stuck(True, NOW + 3600)


SETUP = "preparing Compiling the game code 10%"


def test_a_setup_that_keeps_saying_preparing_stays_at_starting():
    """WWHD's first launch: minutes of setup said `preparing <step>`, then `started`."""
    state = stay()
    for later, word in enumerate(("preparing", "preparing Extracting the game files", SETUP), start=1):
        state = state.heard(word)
        assert state.phase(NOW + 600 * later) == STARTING
    assert not state.focus(True, NOW).stuck(True, NOW + 3600)
    assert state.heard("started").phase(NOW + 3600) == RUNNING


def test_the_setup_s_step_is_shown_under_starting_with_the_way_out():
    title, line = stay(word=SETUP).words(NOW)
    assert title == "Starting A Game"
    assert line.startswith("Compiling the game code 10%")
    assert "B  Stop" in line
    assert stay(word="preparing").words(NOW)[1] == "Getting it ready. The game opens next."


def test_a_setup_can_be_stopped():
    state = stay(word=SETUP).focus(True, NOW + 300)
    assert state.listens(True, NOW + 300)
    asked = state.press("back", NOW + 300)
    assert asked.phase(NOW + 300) == ASKING
    assert "Stop the setup" in asked.words(NOW + 300)[1]
    assert asked.press("back", NOW + 300).phase(NOW + 300) == STARTING
    stopping = asked.press("ok", NOW + 301)
    assert stopping.phase(NOW + 301) == STOPPING
    assert "setup" in stopping.words(NOW + 301)[1]
    assert stopping.kill_due(NOW + 301 + GRACE_SECONDS)
