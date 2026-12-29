"""The build (plain game or a mod) last chosen for each game, kept on disk.

An Install runs behind the grid, so the menu that chose its mod is gone by the
time it lands; reopened on the default, the next Play ran a build nobody chose.
"""

from __future__ import annotations

from dataclasses import dataclass, replace
from pathlib import Path

from .remembered import load, save
from .variants import state_dir

# The plain game on disk; None from `last` means nothing was chosen.
PLAIN = ""


def path() -> Path:
    return state_dir() / "builds.json"


def key_of(game) -> str:
    return f"{game.platform}/{game.id}"


@dataclass(frozen=True)
class Builds:
    where: Path
    chosen: dict

    @classmethod
    def open(cls, where: Path | None = None) -> Builds:
        where = where or path()
        return cls(where, {k: v for k, v in load(where).items() if isinstance(v, str)})

    def last(self, game) -> str | None:
        """PLAIN for the plain game, a variant's name, or None when none was chosen."""
        return self.chosen.get(key_of(game))

    def keep(self, game, variant: str | None) -> Builds:
        chosen = {**self.chosen, key_of(game): variant or PLAIN}
        if chosen == self.chosen:
            return self
        save(self.where, chosen)
        return replace(self, chosen=chosen)
