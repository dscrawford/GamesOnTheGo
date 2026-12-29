"""What the client says while it gets a game ready: GOTG_STARTING.

The client writes `preparing`, then `started` just before the emulator
(play_starting in cmd-play.sh). GOTG's window says "Starting" until then and
that the game is running after (staying.py).
"""

from __future__ import annotations

import os

STARTED = "started"
# A client older than GOTG_STARTING never writes: past this, its game is taken to be running.
ACK_SECONDS = 5.0


def said(path: str) -> str | None:
    """What the client wrote last; None while it has written nothing."""
    try:
        with open(path) as text:
            return text.read().strip() or None
    except OSError:
        return None


def file_in(where: str) -> str:
    return os.path.join(where, "starting")
