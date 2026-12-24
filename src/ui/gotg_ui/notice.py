"""Two lines on a screen of our own, for the moments the grid is not up."""

from __future__ import annotations

import sys
import time
from collections.abc import Callable


def show(words: tuple[str, str], done: Callable[[], bool]) -> None:
    """Keep `words` on screen until `done`; without pygame or a display, wait all the same."""
    try:
        import pygame
    except ImportError:
        while not done():
            time.sleep(0.1)
        return

    from . import config, display, theme

    pygame.init()
    try:
        try:
            shown = display.open(theme.WINDOW, fullscreen=config.fullscreen())
        except pygame.error as error:
            print(f"gotg-ui: no window for {words[0]!r}: {error}", file=sys.stderr)
            shown = None
        if shown is not None:
            screen = shown.surface
            screen.fill(theme.BACKGROUND)
            width, height = screen.get_size()
            for i, (line, size, colour) in enumerate(((words[0], 64, theme.TEXT), (words[1], 36, theme.TEXT_DIM))):
                text = pygame.font.Font(None, size).render(line, True, colour)
                screen.blit(text, text.get_rect(center=(width // 2, height // 2 - 40 + i * 80)))
        while not done():
            if shown is not None:
                pygame.event.pump()
                shown.present()
            time.sleep(0.1)
    finally:
        pygame.quit()
