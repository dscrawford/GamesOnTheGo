"""Which releases are one game: Retool's clone lists, read the way Retool reads them.

A title's slug already joins its regions when they share a name. The clone
lists join the ones that do not ("Magical Tetris Challenge" is "Defi au Tetris
Magique" in Europe) and split the ones that share a name but are different
games (Japan's Bomberman 64). clonelists/<platform>.json is vendored from
unexpectedpanda/retool-clonelists-metadata (BSD-3, clonelists/LICENSE);
clonelists/local.json is ours, in the same shape, keyed by platform.
"""

from __future__ import annotations

import functools
import json
import re
from dataclasses import dataclass
from pathlib import Path

from .slugify import title_slug

CLONELISTS = Path(__file__).with_name("clonelists")


@dataclass(frozen=True)
class _Term:
    group: str
    term: str
    kind: str  # "" (short name) | "regionFree" | "regex"
    filters: tuple[tuple[frozenset[str], str, str], ...]  # (regions, substring, group)


def _short(name: str) -> str:
    return name.split(" (", 1)[0].strip().casefold()


def _tags(name: str) -> list[str]:
    return re.findall(r"\(([^)]*)\)", name)


def _region_free(name: str, regions: set[str]) -> str:
    """The name without the tag that lists its regions, as Retool's regionFree names it."""
    for tag in _tags(name):
        if {p.strip().casefold() for p in tag.split(",")} <= regions:
            name = name.replace(f" ({tag})", "", 1)
            break
    return name.strip().casefold()


def _terms(variants: list[dict]) -> list[_Term]:
    out = []
    for variant in variants:
        for title in variant.get("titles") or []:
            filters = tuple(
                (
                    frozenset(r.casefold() for r in f.get("conditions", {}).get("matchRegions", [])),
                    f.get("conditions", {}).get("matchString", ""),
                    f.get("results", {}).get("group", ""),
                )
                for f in title.get("filters", [])
            )
            out.append(_Term(variant["group"], title["searchTerm"], title.get("nameType", ""), filters))
    return out


@functools.cache
def _load(platform: str) -> tuple[list[_Term], dict[str, _Term], set[str]]:
    terms: list[_Term] = []
    path = CLONELISTS / f"{platform}.json"
    if path.is_file():
        terms += _terms(json.loads(path.read_text()).get("variants", []))
    local = CLONELISTS / "local.json"
    if local.is_file():
        # Ours come last so they win over Retool's for the same name.
        terms += _terms(json.loads(local.read_text()).get(platform, []))
    by_short = {t.term.casefold(): t for t in terms if not t.kind}
    regions = {r.casefold() for t in terms for f in t.filters for r in f[0]} | _NO_INTRO_REGIONS
    return [t for t in terms if t.kind], by_short, regions


_NO_INTRO_REGIONS = {
    r.casefold()
    for r in (
        "USA",
        "World",
        "Europe",
        "Japan",
        "Germany",
        "France",
        "Spain",
        "Italy",
        "Netherlands",
        "Sweden",
        "Australia",
        "UK",
        "United Kingdom",
        "Scandinavia",
        "Korea",
        "China",
        "Taiwan",
        "Asia",
        "Brazil",
        "Canada",
        "Latin America",
        "Hong Kong",
        "Russia",
        "Denmark",
        "Norway",
        "Finland",
        "Portugal",
        "Greece",
        "Poland",
        "Belgium",
        "Austria",
        "Switzerland",
        "Ireland",
        "New Zealand",
        "India",
        "Mexico",
        "Argentina",
        "South Africa",
    )
}


def _filtered(term: _Term, name: str) -> str:
    regions = {p.strip().casefold() for tag in _tags(name) for p in tag.split(",")}
    for want, needle, group in term.filters:
        if want and not (want & regions):
            continue
        if needle and needle.casefold() not in name.casefold():
            continue
        return group or term.group
    return term.group


def group_name(platform: str, name: str) -> str:
    """The Retool group a release name belongs to, or "" when no list names it."""
    stem = re.sub(r"\.[A-Za-z0-9]{1,4}$", "", name)
    special, by_short, regions = _load(platform)
    for term in special:
        if term.kind == "regex":
            if re.search(term.term, stem):
                return _filtered(term, stem)
        elif _region_free(stem, regions) == term.term.casefold():
            return _filtered(term, stem)
    term = by_short.get(_short(stem))
    return _filtered(term, stem) if term else ""


def group_key(platform: str, name: str, slug: str) -> str:
    """The id every release of one game shares: the clone list's group, else the slug."""
    group = group_name(platform, name)
    return title_slug(group) if group else slug
