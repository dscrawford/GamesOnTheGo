"""A ring of dots going round: what a row shows while its answer is on the way.

No pygame here; draw_grid.py paints the dots at these places and weights.
"""

from __future__ import annotations

import math

DOTS = 8
# One turn a second reads as busy without looking frantic on a television.
PERIOD = 1.0
# The dot just passed fades over this many places behind the head.
TAIL = 5


def dots(now: float, count: int = DOTS, period: float = PERIOD) -> tuple[tuple[float, float, float], ...]:
    """Each dot as (x, y, weight): x and y on a unit circle, clockwise from the top; weight 1 at the head, 0 off."""
    head = int((now % period) / period * count)
    out = []
    for i in range(count):
        behind = (head - i) % count
        weight = max(0.0, 1.0 - behind / TAIL)
        angle = 2 * math.pi * i / count
        out.append((math.sin(angle), -math.cos(angle), weight))
    return tuple(out)


def blend(off: tuple[int, int, int], on: tuple[int, int, int], weight: float) -> tuple[int, int, int]:
    """A colour `weight` of the way from `off` to `on`, so a dot fades into its panel without alpha."""
    w = min(1.0, max(0.0, weight))
    return tuple(round(a + (b - a) * w) for a, b in zip(off, on, strict=True))
