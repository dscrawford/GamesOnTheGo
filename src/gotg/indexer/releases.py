"""Which releases of a game the importer keeps, and which game each one is.

One retail release per game, region and title rather than one per game: somebody
may want the Japanese release, or the European one in their language, which
No-Intro names by its own title ("Pokemon - Blaue Edition"). The browser shows
the group as one game and offers the rest (service/catalog_query).
"""

from __future__ import annotations

import collections
import contextlib
import contextvars
import re
from collections.abc import Iterator

from .clones import group_key
from .slugify import ParsedRom, select_1g1r


def languages(name: str) -> list[str]:
    """The release's language tag; slugify reads only lists of two or more, and "(De)" is one."""
    tags = re.findall(r"\(([^)]*)\)", name)
    tag = next((t for t in tags if re.fullmatch(r"[A-Z][a-z](,[A-Z][a-z])*", t)), "")
    return tag.split(",") if tag else []


def stamp(op, platform: str, name: str, p: ParsedRom):
    """The op, told which game it is a release of."""
    op.group = group_key(platform, name, p.slug)
    op.revision = p.revision
    op.languages = ",".join(languages(name))
    return op


# File names in the source being planned whose bytes a catalog entry already
# names. Set by planner.plan_source, so plan.py's calls need no new argument.
_HELD: contextvars.ContextVar[frozenset[str]] = contextvars.ContextVar("held", default=frozenset())


@contextlib.contextmanager
def holding(names: frozenset[str]) -> Iterator[None]:
    token = _HELD.set(names)
    try:
        yield
    finally:
        _HELD.reset(token)


def select_releases(candidates: list[tuple[str, ParsedRom]]) -> list[ParsedRom]:
    """One retail release per region and title. Empty when nothing is retail.

    A release the catalog already holds is kept as it is: saves and installs are
    keyed by its id, so a better-ranked dump with the same id merges into it
    rather than taking the id over. Otherwise English wins, then select_1g1r's
    order (latest revision, fewest variant tags).

    Keyed by region alone, every European edition but one lost its place, and
    414 ids already in the catalog fell out of the plan (2026-12-30).
    """
    held = _HELD.get()
    by_title: dict[tuple[str, str], list[tuple[str, ParsedRom]]] = collections.defaultdict(list)
    for name, p in candidates:
        by_title[(p.region, p.slug)].append((name, p))
    kept = []
    for members in by_title.values():
        holders = [p for name, p in members if name in held]
        english = [p for name, p in members if not languages(name) or "En" in languages(name)]
        winner = select_1g1r(english) or select_1g1r([p for _, p in members])
        kept.extend(holders)
        # A new revision is a new id beside the held one, not a takeover of it.
        if winner is not None and winner.entry_id not in {h.entry_id for h in holders}:
            kept.append(winner)
    return kept


def by_game(platform: str, parsed: list[tuple[str, ParsedRom]]) -> dict[str, list[tuple[str, ParsedRom]]]:
    groups: dict[str, list[tuple[str, ParsedRom]]] = collections.defaultdict(list)
    for name, p in parsed:
        groups[group_key(platform, name, p.slug)].append((name, p))
    return groups
