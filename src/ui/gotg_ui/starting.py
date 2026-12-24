"""A window of ours until the game is about to have one of its own.

In Game Mode Steam goes back to its own screen while GOTG has no window, and
pressing GOTG there starts a second picker. The grid used to close on Play
while the client still had a download, a save pull or a build to do. So the
picker says "Starting ..." until the client writes `started` to GOTG_STARTING
(play_starting in cmd-play.sh), just before the emulator.
"""

from __future__ import annotations

import os
import time
from collections.abc import Callable

STARTED = "started"
# A client older than GOTG_STARTING never writes: past this, go as the picker always went.
ACK_SECONDS = 5.0
WORDS = "Getting it ready. The game opens next."


def said(path: str) -> str | None:
    """What the client wrote last; None while it has written nothing."""
    try:
        with open(path) as text:
            return text.read().strip() or None
    except OSError:
        return None


def over(word: str | None, waited: float, gone: bool) -> bool:
    """Whether the window can go: `gone` is the client ended, or the session is ending."""
    return gone or word == STARTED or (word is None and waited >= ACK_SECONDS)


def hold(title: str, path: str, gone: Callable[[], bool]) -> None:
    """Show "Starting <title>" until `over`. No input is read and danstick is never asked."""
    from . import notice

    began = time.monotonic()
    notice.show((f"Starting {title}", WORDS), lambda: over(said(path), time.monotonic() - began, gone()))


def file_in(where: str) -> str:
    return os.path.join(where, "starting")
