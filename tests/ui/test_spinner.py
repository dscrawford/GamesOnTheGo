"""The ring of dots a waiting row shows: that it turns, and fades behind its head."""

from __future__ import annotations

import pytest

from gotg_ui.spinner import DOTS, PERIOD, blend, dots

# A monotonic clock counts from boot, so the tests start well past zero.
NOW = 10_000.0


def head(now):
    return max(range(DOTS), key=lambda i: dots(now)[i][2])


def test_one_dot_leads_and_the_rest_fade_behind_it():
    weights = sorted((w for _, _, w in dots(NOW)), reverse=True)
    assert weights[0] == 1.0
    assert weights[1] < 1.0
    assert weights[-1] == 0.0


def test_it_goes_round_once_a_period():
    first = head(NOW)
    assert head(NOW + PERIOD / DOTS) == (first + 1) % DOTS
    assert head(NOW + PERIOD) == first


def test_the_dots_sit_on_a_unit_circle_starting_at_the_top():
    x, y, _ = dots(NOW)[0]
    assert (x, y) == pytest.approx((0.0, -1.0))
    for x, y, _ in dots(NOW):
        assert x * x + y * y == pytest.approx(1.0)


def test_a_faded_dot_is_the_panel_and_a_lit_one_the_text():
    panel, text = (38, 38, 44), (232, 232, 236)
    assert blend(panel, text, 0.0) == panel
    assert blend(panel, text, 1.0) == text
    assert blend(panel, text, 2.0) == text
    assert blend(panel, text, 0.5) == (135, 135, 140)
