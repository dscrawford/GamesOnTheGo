"""What the client says while it gets a game ready: GOTG_STARTING.

The client writes `preparing`, then `started` just before the emulator
(play_starting in cmd-play.sh). A port with a first-run setup writes
`preparing <step>` while it builds, and `started` itself before the game
(env/starting.sh). GOTG's window says "Starting" until then and that the game
is running after (staying.py).
"""

from __future__ import annotations

import os

STARTED = "started"
PREPARING = "preparing"
# What fits under the title at the window's width; a longer step is cut.
STEP_CHARS = 60
# A client older than GOTG_STARTING never writes: past this, its game is taken to be running.
ACK_SECONDS = 5.0


def said(path: str) -> str | None:
    """What the client wrote last; None while it has written nothing."""
    try:
        with open(path) as text:
            return text.read().strip() or None
    except OSError:
        return None


def step(word: str | None) -> str | None:
    """The setup's step in a `preparing <step>`, printable; None for a bare one."""
    if not word or not word.startswith(PREPARING + " "):
        return None
    text = "".join(c for c in word[len(PREPARING) + 1 :] if c.isprintable()).strip()
    if len(text) > STEP_CHARS:
        text = text[: STEP_CHARS - 1].rstrip() + "…"
    return text or None


def file_in(where: str) -> str:
    return os.path.join(where, "starting")
