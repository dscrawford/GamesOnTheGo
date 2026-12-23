"""Whether a pointer motion may move the selection, once a pad or key has.

A Steam Controller is a mouse too (trackpad, gyro): its jitter must not undo the stick's steps.
"""

from __future__ import annotations

from dataclasses import dataclass, replace

# Frame pixels the pointer must travel from where a step left it. Well past
# trackpad and gyro jitter, well short of one key of the on-screen keyboard.
WAKE = 24

Pos = tuple[int, int]


@dataclass(frozen=True)
class Pointer:
    """Where the pointer was last seen, and where it was parked by a step."""

    last: Pos | None = None
    parked: bool = False
    anchor: Pos | None = None

    def stepped(self) -> Pointer:
        """A pad or key moved the selection: the pointer stops driving it."""
        return replace(self, parked=True, anchor=self.last)

    def moved(self, pos: Pos, rel: Pos) -> tuple[Pointer, bool]:
        """A motion to `pos`; whether hover may act on it."""
        if rel == (0, 0):
            return replace(self, last=pos), False
        if not self.parked:
            return replace(self, last=pos), True
        anchor = self.anchor if self.anchor is not None else pos
        if (pos[0] - anchor[0]) ** 2 + (pos[1] - anchor[1]) ** 2 >= WAKE**2:
            return Pointer(last=pos), True
        return replace(self, last=pos, anchor=anchor), False
