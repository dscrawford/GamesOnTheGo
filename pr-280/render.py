"""Before/after: the on-screen keyboard after stick steps with trackpad jitter.

Replays one event sequence through the real Keyboard, key_at, draw_keyboard and
Pointer: four stick steps right, each followed by a 1-2 px pointer twitch.
Before, every motion is hover (the old loop); after, Pointer gates it.
Run with PYTHONPATH=<repo>/src/ui and SDL_VIDEODRIVER=dummy.
"""

import os
import sys

os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
import pygame  # noqa: E402

from gotg_ui.draw_keyboard import draw_keyboard, key_at, key_rects  # noqa: E402
from gotg_ui.keyboard import Keyboard  # noqa: E402
from gotg_ui.pointer import WAKE, Pointer  # noqa: E402
from gotg_ui.theme import WINDOW  # noqa: E402

out = sys.argv[1]
pygame.init()
pygame.display.set_mode((1, 1))
fonts = {}


def font_at(size):
    if size not in fonts:
        fonts[size] = pygame.font.Font(None, size)
    return fonts[size]


board = Keyboard()
rects = key_rects(board, font_at, WINDOW)
x, y, w, h = rects[board.row][board.col]
parked = (x + w // 2, y + h // 2)  # the pointer rests on the starting key
twitches = [(1, 0), (-1, 1), (2, -1), (-2, 0)]


def replay(gated):
    typing, pointer, pos = board.with_text("zel"), Pointer(), parked
    pointer, _ = pointer.moved(pos, (1, 1))
    for dx, dy in twitches:
        typing = typing.move(1, 0)  # the stick
        pointer = pointer.stepped()
        pos = (pos[0] + dx, pos[1] + dy)  # the resting thumb
        pointer, hovers = pointer.moved(pos, (dx, dy))
        if hovers or not gated:
            over = key_at(typing, font_at, WINDOW, pos)
            if over is not None:
                typing = typing.at(*over)
    return typing, pos


def panel(title, gated):
    typing, pos = replay(gated)
    surf = pygame.Surface(WINDOW)
    draw_keyboard(surf, font_at, typing)
    pygame.draw.circle(surf, (255, 80, 80), pos, 9, 3)
    pygame.draw.line(surf, (255, 80, 80), (pos[0] - 14, pos[1]), (pos[0] + 14, pos[1]), 2)
    pygame.draw.line(surf, (255, 80, 80), (pos[0], pos[1] - 14), (pos[0], pos[1] + 14), 2)
    key = typing.rows[typing.row][typing.col]
    surf.blit(font_at(52).render(title, True, (255, 255, 255)), (40, 40))
    lines = [
        f"4 stick steps right from '{board.rows[board.row][board.col]}', each followed by a 1-2 px pointer twitch",
        f"selected after: '{key}'   (red cross = parked pointer; hover wakes at {WAKE} px)",
    ]
    for i, line in enumerate(lines):
        surf.blit(font_at(30).render(line, True, (200, 200, 200)), (40, 110 + i * 36))
    return surf, key


before, kb = panel("Before: jitter snaps the cursor back", gated=False)
after, ka = panel("After: the stick's steps stay", gated=True)
sheet = pygame.Surface((WINDOW[0] * 2 + 20, WINDOW[1]))
sheet.fill((60, 60, 60))
sheet.blit(before, (0, 0))
sheet.blit(after, (WINDOW[0] + 20, 0))
pygame.image.save(sheet, out)
print("before", kb, "after", ka)
