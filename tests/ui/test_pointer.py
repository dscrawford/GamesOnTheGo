"""Behaviour of gotg_ui.pointer.Pointer; its module docstring says why it exists."""

from __future__ import annotations

from gotg_ui.pointer import WAKE, Pointer


def test_a_pointer_nobody_has_stepped_over_hovers():
    _, hovers = Pointer().moved((100, 100), (3, 0))
    assert hovers


def test_jitter_after_a_step_moves_nothing():
    pointer, _ = Pointer().moved((640, 400), (5, 0))
    pointer = pointer.stepped()
    for dx in (1, -2, 3, -1, 2):
        pointer, hovers = pointer.moved((640 + dx, 400 + dx), (dx, dx))
        assert not hovers, "a thumb resting on the trackpad"


def test_a_real_move_after_a_step_hovers_again():
    pointer, _ = Pointer().moved((640, 400), (5, 0))
    pointer, hovers = pointer.stepped().moved((640 + WAKE, 400), (WAKE, 0))
    assert hovers
    _, hovers = pointer.moved((641 + WAKE, 400), (1, 0))
    assert hovers, "and keeps hovering until the next step"


def test_the_distance_is_from_where_the_step_left_it():
    pointer, _ = Pointer().moved((640, 400), (5, 0))
    pointer = pointer.stepped()
    pointer, _ = pointer.moved((640 + WAKE - 1, 400), (WAKE - 1, 0))
    pointer, hovers = pointer.moved((640, 400), (1 - WAKE, 0))
    assert not hovers, "back and forth over the same spot is still jitter"


def test_a_step_before_any_motion_parks_at_the_first_one():
    pointer, hovers = Pointer().stepped().moved((300, 300), (2, 2))
    assert not hovers
    _, hovers = pointer.moved((300 + WAKE, 300), (WAKE, 0))
    assert hovers


def test_a_motion_that_did_not_move_is_never_hover():
    _, hovers = Pointer().moved((100, 100), (0, 0))
    assert not hovers, "SDL's synthetic motion, on a window gaining focus"
