"""Leaving GOTG takes intent: B held on the grid, and the way back from a game.

B held half a second leaves, as every hold in the overlay's menu is half a
second (menu.rs); a tap only says what a hold would do. In a stream, a stray
press used to end the session and the stream with it.

A game started from the grid is waited on, not exec'd into, so the picker can
come back. The overlay over it is told where to say which way out was taken
(GOTG_LEAVE, gotg-killswitch's --leave): `exit` ends GOTG, anything else --
`back`, or nothing because the game quit on its own -- is the grid again.
"""

from __future__ import annotations

import fcntl
import os
import time
from dataclasses import dataclass, replace

# The overlay's EXIT_SECONDS and CLOSE_SECONDS.
HOLD_SECONDS = 0.5
# How long a tap's "hold B to leave" stays up.
SAID_SECONDS = 1.5

BACK = "back"
EXIT = "exit"

# The overlay holds the file locked while it pushes the saves (a minute at
# most, after the game's grace); past this the picker reads what is there.
LOCK_WAIT_SECONDS = 120.0


@dataclass(frozen=True)
class Leaving:
    """B on the grid: down since when, and until when a tap's hint shows."""

    since: float | None = None
    said_until: float = 0.0

    def down(self, now: float) -> Leaving:
        return self if self.since is not None else replace(self, since=now)

    def up(self, now: float) -> Leaving:
        """Let go: short of the hold it was a tap, which shows the hint."""
        if self.since is None:
            return self
        return Leaving(said_until=now + SAID_SECONDS)

    def progress(self, now: float) -> float:
        if self.since is None:
            return 0.0
        return min(1.0, max(0.0, (now - self.since) / HOLD_SECONDS))

    def left(self, now: float) -> bool:
        return self.since is not None and now - self.since >= HOLD_SECONDS - 1e-3

    def showing(self, now: float) -> bool:
        return self.since is not None or now < self.said_until


def after(word: str) -> str:
    """Which way out a finished game leaves: only the overlay's `exit` is out."""
    return EXIT if word.strip() == EXIT else BACK


def read_word(path: str, wait: float = LOCK_WAIT_SECONDS, poll: float = 0.1) -> str:
    """What the overlay said in `path`, once it has let go of the file."""
    deadline = time.monotonic() + wait
    try:
        with open(path, encoding="utf-8") as handle:
            while True:
                try:
                    fcntl.flock(handle, fcntl.LOCK_SH | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    if time.monotonic() >= deadline:
                        break
                    time.sleep(poll)
            return handle.read(16)
    except OSError:
        return ""


def leave_dir() -> str:
    """A private directory for the word, under XDG_RUNTIME_DIR when there is one."""
    import tempfile

    base = os.environ.get("XDG_RUNTIME_DIR")
    if not base or not os.path.isdir(base):
        base = None
    return tempfile.mkdtemp(prefix="gotg-leave-", dir=base)
