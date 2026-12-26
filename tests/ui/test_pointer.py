"""Behaviour of gotg_ui.pointer; its module docstring says why it exists."""

from __future__ import annotations

from gotg_ui.pointer import IGNORED, Pointer, moved_line


def test_a_pointer_nobody_has_stepped_over_hovers():
    _, hovers = Pointer().moved((3, 0))
    assert hovers


def test_jitter_after_a_step_moves_nothing():
    pointer = Pointer().stepped()
    for dx in (1, -2, 3, -1, 2):
        pointer, hovers = pointer.moved((dx, dx))
        assert not hovers, "a thumb resting on the trackpad"


def test_a_slow_drift_after_a_step_never_hovers():
    # Steam holds the Deck's trackpads and the Puck, so their drift reaches SDL.
    pointer = Pointer().stepped()
    for _ in range(200):
        pointer, hovers = pointer.moved((1, 0))
        assert not hovers


def test_a_swipe_after_a_step_does_not_hover_either():
    pointer, hovers = Pointer().stepped().moved((80, 40))
    assert not hovers, "a thumb crossing the trackpad on its way to a button"


def test_a_click_hands_the_selection_back_to_the_pointer():
    pointer = Pointer().stepped().clicked()
    _, hovers = pointer.moved((1, 0))
    assert hovers
    _, hovers = pointer.stepped().moved((1, 0))
    assert not hovers, "until the next step"


def test_the_first_ignored_motion_of_a_step_is_counted_from_one():
    pointer = Pointer().stepped()
    pointer, _ = pointer.moved((2, 0))
    assert pointer.ignored == 1
    pointer, _ = pointer.moved((2, 0))
    assert pointer.ignored == 2
    assert pointer.stepped().ignored == 0, "each step is counted afresh"


def test_a_motion_that_did_not_move_is_never_hover():
    pointer, hovers = Pointer().moved((0, 0))
    assert not hovers, "SDL's synthetic motion, on a window gaining focus"
    _, hovers = pointer.stepped().moved((0, 0))
    assert not hovers


def test_the_ignored_line_names_what_happened():
    assert IGNORED.startswith("gotg-ui: pointer motion ignored")


def test_a_selection_change_says_what_moved_it():
    line = moved_line("pointer", (0, 3), (0, 7))
    assert line == "gotg-ui: selection moved by pointer: page 1 tile 4 -> page 1 tile 8"
    assert moved_line("pad", (2, 0), (1, 5)) == "gotg-ui: selection moved by pad: page 3 tile 1 -> page 2 tile 6"


def test_no_change_is_no_line():
    assert moved_line("refresh", (0, 3), (0, 3)) is None
