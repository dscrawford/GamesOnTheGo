"""One picker per user: a second one must leave the first one's danstick alone.

In Game Mode, pressing GOTG while the first picker waits on a game that is
still starting opens another picker. Its `ensure_daemon --fresh --follow <pid>`
names a new session, so danstick replaced the daemon and the game lost every
controller. The lock is a flock: it goes with the process, however that ends.
"""

from __future__ import annotations

import fcntl
import os
from pathlib import Path

from .variants import state_dir


def lock_path() -> Path:
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    base = Path(runtime) if runtime and os.path.isdir(runtime) else state_dir()
    return base / "gotg-picker.lock"


def claim(where: Path | None = None) -> int | None:
    """The lock's fd, held until this process ends; None while another picker holds it."""
    where = where or lock_path()
    where.parent.mkdir(parents=True, exist_ok=True)
    # Not inheritable (Python's default), so a game the picker starts never holds it.
    fd = os.open(where, os.O_RDWR | os.O_CREAT, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except BlockingIOError:
        os.close(fd)
        return None
    os.ftruncate(fd, 0)
    os.write(fd, f"{os.getpid()}\n".encode())
    return fd


def holder(where: Path | None = None) -> int | None:
    """The pid the running picker wrote, for the trace."""
    try:
        return int((where or lock_path()).read_text().strip())
    except (OSError, ValueError):
        return None


SAY_SECONDS = 4.0
WORDS = ("GOTG is already open", "It is still running, with its game and controllers as they were.")


def tell(seconds: float = SAY_SECONDS) -> None:
    """Say so on screen for a moment: in Game Mode a picker that quits at once
    looks like the press did nothing. No input is read and danstick is never asked."""
    import time

    import pygame

    from . import config, display, theme

    pygame.init()
    try:
        shown = display.open(theme.WINDOW, fullscreen=config.fullscreen())
        screen = shown.surface
        screen.fill(theme.BACKGROUND)
        width, height = screen.get_size()
        for i, (words, size, colour) in enumerate(((WORDS[0], 64, theme.TEXT), (WORDS[1], 36, theme.TEXT_DIM))):
            text = pygame.font.Font(None, size).render(words, True, colour)
            screen.blit(text, text.get_rect(center=(width // 2, height // 2 - 40 + i * 80)))
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            pygame.event.pump()
            shown.present()
            time.sleep(0.1)
    finally:
        pygame.quit()
