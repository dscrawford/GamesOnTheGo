"""Temporary: what player one's handle does after a join, idle and with every core busy. Removed before merge."""

import contextlib
import os
import subprocess
import sys
import time

import pytest
from test_pairing import (
    BTN_SOUTH,
    PUBLISH_WITHIN,
    _flush,
    _open,
    _pads,
    _pressed_on,
    _seat_alone,
    _wait_clone,
    _why_dead,
)


@contextlib.contextmanager
def _busy(on: bool):
    spinners = [
        subprocess.Popen([sys.executable, "-c", "while True: pass"]) for _ in range(os.cpu_count() if on else 0)
    ]
    try:
        yield
    finally:
        for spinner in spinners:
            spinner.kill()
            spinner.wait()


@pytest.mark.parametrize("busy", [False, True])
@pytest.mark.parametrize("round_", range(6))
def test_diag_join_latency(daemon, round_, busy):
    node = os.environ.get("NODE_NAME", "?")
    with _pads(2) as (first, second):
        room = _open(daemon)
        _seat_alone(room, first)
        before = _wait_clone(1, PUBLISH_WITHIN)
        fd = os.open(before[0], os.O_RDONLY | os.O_NONBLOCK)
        try:
            with _busy(busy):
                _seat_alone(room, second)
                _flush(fd)
                sent = time.monotonic()
                first.down(BTN_SOUTH)
                got = _pressed_on(fd, 1, 0.3)
                first.up(BTN_SOUTH)
                why = "" if got is not None else _why_dead(first, fd, daemon)
            label = f"DIAG {node} busy={busy} round {round_}"
            if got is not None:
                pytest.fail(f"{label}: {round((got - sent) * 1000)} ms after the join")
            pytest.fail(f"{label}: not within 0.3 s; {why}")
        finally:
            os.close(fd)
