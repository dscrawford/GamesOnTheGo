"""What this user last played, asked of the client (`gotg played --json`).

The service keeps it per user, so a game started on another machine or the
website is first here too. No answer (offline, an older client) is no
history: the grid keeps the catalog's order.
"""

from __future__ import annotations

import json

from . import client

# The client asks the service; the grid is drawn meanwhile.
ASK_TIMEOUT = 15
VERSION = 1


def parse(text: str | None) -> dict[tuple[str, str], int]:
    """(platform, id) -> when last played, from the client's JSON; {} for anything else."""
    try:
        data = json.loads(text or "")
    except (TypeError, ValueError):
        return {}
    if not isinstance(data, dict) or data.get("version") != VERSION or not isinstance(data.get("played"), list):
        return {}
    found: dict[tuple[str, str], int] = {}
    for item in data["played"]:
        if not isinstance(item, dict):
            continue
        platform, game_id, when = item.get("platform"), item.get("id"), item.get("last_played")
        if isinstance(platform, str) and isinstance(game_id, str) and type(when) is int:
            found[(platform, game_id)] = when
    return found


def ask() -> dict[tuple[str, str], int]:
    return parse(client.ask(["played", "--json"], ASK_TIMEOUT))
