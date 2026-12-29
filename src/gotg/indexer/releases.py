"""Which releases of a game the importer keeps, and which game each one is.

One retail release per game and region rather than one per game: somebody may
want the Japanese release, or the European one with their language. The
browser shows the group as one game and offers the rest (service/catalog_query).
"""

from __future__ import annotations

import collections
import re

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


def select_releases(candidates: list[tuple[str, ParsedRom]]) -> list[ParsedRom]:
    """One retail release per region. Within a region English wins, then select_1g1r's order
    (latest revision, fewest variant tags). Empty when nothing is retail."""
    by_region: dict[str, list[tuple[str, ParsedRom]]] = collections.defaultdict(list)
    for name, p in candidates:
        by_region[p.region].append((name, p))
    kept = []
    for members in by_region.values():
        english = [p for name, p in members if not languages(name) or "En" in languages(name)]
        winner = select_1g1r(english) or select_1g1r([p for _, p in members])
        if winner is not None:
            kept.append(winner)
    return kept


def by_game(platform: str, parsed: list[tuple[str, ParsedRom]]) -> dict[str, list[tuple[str, ParsedRom]]]:
    groups: dict[str, list[tuple[str, ParsedRom]]] = collections.defaultdict(list)
    for name, p in parsed:
        groups[group_key(platform, name, p.slug)].append((name, p))
    return groups
