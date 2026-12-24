"""Temporary: how late player one's first press after a join arrives. Removed before merge."""

import os
import time

import pytest
from test_pairing import BTN_SOUTH, PUBLISH_WITHIN, _flush, _open, _pads, _pressed_on, _seat_alone, _wait_clone


@pytest.mark.parametrize("round_", range(12))
def test_diag_join_latency(daemon, round_):
    with _pads(2) as (first, second):
        room = _open(daemon)
        _seat_alone(room, first)
        before = _wait_clone(1, PUBLISH_WITHIN)
        fd = os.open(before[0], os.O_RDONLY | os.O_NONBLOCK)
        try:
            _seat_alone(room, second)
            _flush(fd)
            sent = time.monotonic()
            first.down(BTN_SOUTH)
            got = _pressed_on(fd, 1, 3.0)
            first.up(BTN_SOUTH)
        finally:
            os.close(fd)
    pytest.fail(f"DIAG round {round_}: {None if got is None else round((got - sent) * 1000)} ms after the join")
