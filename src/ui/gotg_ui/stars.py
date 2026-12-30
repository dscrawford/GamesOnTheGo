"""The starred build of each game: the one a launch naming none runs, without asking.

The client keeps them (`gotg star`, stars.sh) on the service with a copy on
disk; this reads that copy, which costs nothing when a menu opens, and asks the
client to change one. `gotg star --json` at startup brings the copy up to date
with what another machine or the website starred.
"""

from __future__ import annotations

import json
from pathlib import Path

from .client import ask
from .variants import state_dir

# Pulling from the service may wait on it; nothing waits on the pull.
PULL_TIMEOUT = 15
# A star is written here at once; the service is the client's business after.
SET_TIMEOUT = 15


def path() -> Path:
    return state_dir() / "stars.json"


def parse(data: object) -> dict[str, str]:
    """`{"<platform>/<id>": "<variant>" | ""}` from the file, keeping only strings."""
    stars = data.get("stars") if isinstance(data, dict) else None
    if not isinstance(stars, dict):
        return {}
    return {k: v for k, v in stars.items() if isinstance(k, str) and isinstance(v, str)}


def read(where: Path | None = None) -> dict[str, str]:
    try:
        return parse(json.loads((where or path()).read_text()))
    except (OSError, ValueError):
        return {}


def star_of(game, where: Path | None = None) -> str | None:
    """The game's star ("" the plain game), or None when it has none."""
    return read(where).get(f"{game.platform}/{game.id}")


def pull() -> None:
    """Have the client fetch the service's stars into the file."""
    ask(["star", "--json"], timeout=PULL_TIMEOUT)


def argv(game, variant: str | None) -> list[str]:
    """`gotg star <game> <variant|--plain>`, or `gotg unstar <game>` for None."""
    key = f"{game.platform}/{game.id}"
    if variant is None:
        return ["unstar", key]
    return ["star", key, variant or "--plain"]


def change(game, variant: str | None) -> bool:
    """Star a build ("" plain) or, with None, drop the game's star; whether the client took it."""
    return ask(argv(game, variant), timeout=SET_TIMEOUT) is not None
