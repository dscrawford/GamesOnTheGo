"""Ways to open the picker's window, tried in order until one works."""

from __future__ import annotations

from collections.abc import Callable
from typing import TypeVar

T = TypeVar("T")


def first_that_opens(ways: list[tuple[str, Callable[[], T | None]]], say: Callable[[str, str], None]) -> T:
    """The first way that gives a window; one that raises or gives none is said once and passed over.

    Any exception: SDL raises classes of its own that are not pygame.error,
    and one of them ended every cluster session in a traceback.
    """
    failure: Exception | None = None
    for name, way in ways:
        try:
            shown = way()
        except Exception as error:  # noqa: BLE001 -- see the docstring
            say(name, str(error))
            failure = error
            continue
        if shown is not None:
            return shown
        say(name, "none to be had")
    raise RuntimeError("no way to open a window") from failure
