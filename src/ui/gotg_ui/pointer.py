"""Whether a pointer motion may move the selection, once a pad or key has.

A Steam Controller is a mouse too (trackpads, gyro), and Steam holds those devices so hush.py cannot.
"""

from __future__ import annotations

from dataclasses import dataclass, replace

IGNORED = "gotg-ui: pointer motion ignored: a pad or key moved the selection last; a click hands it back"


@dataclass(frozen=True)
class Pointer:
    """Whether a step has parked hover, and how many motions it has ignored since."""

    parked: bool = False
    ignored: int = 0

    def stepped(self) -> Pointer:
        """A pad or key moved the selection: motion alone never takes it back."""
        return Pointer(parked=True)

    def clicked(self) -> Pointer:
        """A click is somebody using the mouse on purpose."""
        return Pointer()

    def moved(self, rel: tuple[int, int]) -> tuple[Pointer, bool]:
        """A motion by `rel`; whether hover may act on it."""
        if rel == (0, 0):
            return self, False
        if self.parked:
            return replace(self, ignored=self.ignored + 1), False
        return self, True


def moved_line(cause: str, was: tuple[int, int], now: tuple[int, int]) -> str | None:
    """The log line for a selection going from `was` to `now` (page, tile; from 0), or None if it stayed."""
    if was == now:
        return None
    (wp, wt), (np, nt) = was, now
    return f"gotg-ui: selection moved by {cause}: page {wp + 1} tile {wt + 1} -> page {np + 1} tile {nt + 1}"
