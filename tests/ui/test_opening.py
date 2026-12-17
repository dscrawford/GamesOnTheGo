"""The window falls back to the next way when one raises, and says so once."""

import pytest

from gotg_ui.opening import first_that_opens


class SDLError(RuntimeError):
    """Like pygame._sdl2.sdl2.error: not a pygame.error."""


def raises():
    raise SDLError("Parameter 'renderer' is invalid")


def test_a_renderer_that_raises_falls_back_to_the_plain_window_and_is_said_once():
    said = []
    shown = first_that_opens([("renderer", raises), ("window", lambda: "plain")], lambda *line: said.append(line))
    assert shown == "plain"
    assert said == [("renderer", "Parameter 'renderer' is invalid")]


def test_a_renderer_that_works_is_used_and_nothing_is_said():
    said = []
    ways = [("renderer", lambda: "gpu"), ("window", lambda: "plain")]
    shown = first_that_opens(ways, lambda *line: said.append(line))
    assert shown == "gpu"
    assert said == []


def test_a_way_with_none_to_give_is_passed_over():
    said = []
    ways = [("renderer", lambda: None), ("window", lambda: "plain")]
    assert first_that_opens(ways, lambda *line: said.append(line)) == "plain"
    assert said == [("renderer", "none to be had")]


def test_when_nothing_opens_the_last_failure_is_kept():
    with pytest.raises(RuntimeError) as caught:
        first_that_opens([("renderer", raises), ("window", raises)], lambda *line: None)
    assert isinstance(caught.value.__cause__, SDLError)
