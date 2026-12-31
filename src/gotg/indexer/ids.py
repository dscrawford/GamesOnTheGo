"""Kept releases planned onto one id: which one keeps it, and what the others are called.

A slug drops what tells two releases apart ("Card e-Reader+", "(Mega Drive
Mini)"), so two clone-list groups can each keep a release under one id. The
release the catalog already holds keeps the id; saves and installs are keyed
by it. Another source of the same release merges into it.
"""

from __future__ import annotations

import collections
import dataclasses
import logging
import re
from pathlib import Path

from ..contract import ENTRY_ID_RE
from . import plan as pl
from .releases import languages
from .slugify import parse, title_slug

log = logging.getLogger("gotg-importer")

GAME_ACTIONS = frozenset({pl.ACTION_HARDLINK, pl.ACTION_EXTRACT, pl.ACTION_CONVERT, pl.ACTION_ARCHIVE})

# A suffix, never a prefix: the region prefix stays usa/eur/jpn/world, which
# the contract, the catalog's region filter, the picker and Steam all read.
COUNTRY_CODES = {
    "germany": "deu",
    "france": "fra",
    "spain": "esp",
    "italy": "ita",
    "netherlands": "nld",
    "sweden": "swe",
    "australia": "aus",
    "uk": "gbr",
    "united kingdom": "gbr",
    "scandinavia": "scandinavia",
    "korea": "kor",
    "china": "chn",
    "taiwan": "twn",
    "asia": "asia",
    "brazil": "bra",
    "canada": "can",
    "latin america": "latam",
}


def _compose(region: str, slug: str, revision: str) -> str:
    return f"{region}.{slug}" + (f"_{revision}" if revision else "")


def alternative_ids(name: str) -> list[str]:
    """Ids a release could take beside a sibling holding its own, most telling first."""
    p = parse(name)
    out = []
    if "+" in p.base_title:
        plus = title_slug(p.base_title.replace("+", " plus "))
        if plus != p.slug:
            out.append(_compose(p.region, plus, p.revision))
    if p.variants:
        out.append(_compose(p.region, f"{p.slug}_{title_slug(' '.join(p.variants))}", p.revision))
    countries = [
        COUNTRY_CODES[t.strip().lower()] for t in re.findall(r"\(([^)]*)\)", name) if t.strip().lower() in COUNTRY_CODES
    ]
    if len(countries) == 1:
        out.append(_compose(p.region, f"{p.slug}_{countries[0]}", p.revision))
    if languages(name):
        out.append(_compose(p.region, f"{p.slug}_{'_'.join(languages(name)).lower()}", p.revision))
    return [i for i in out if ENTRY_ID_RE.match(i)]


def held_by(op: pl.Op, held: frozenset[str]) -> bool:
    """Whether a catalog entry already names this op's bytes."""
    if op.src in held:
        return True
    prefix = op.src.rstrip("/") + "/"
    return any(path.startswith(prefix) for path in held)


def _rename(op: pl.Op, new_id: str) -> pl.Op:
    dst = op.dst
    if dst:
        parent, base = dst.rsplit("/", 1)
        dst = f"{parent}/{new_id}{base[len(op.entry_id) :]}"
    return dataclasses.replace(op, entry_id=new_id, dst=dst)


def _keeper(ops: list[pl.Op], held: frozenset[str]) -> pl.Op:
    holders = [op for op in ops if held_by(op, held)]
    if holders:
        return holders[0]
    # Nobody holds it yet: what select_1g1r would have kept, fewest variant tags, then name.
    return min(ops, key=lambda op: (len(parse(Path(op.src).name).variants), Path(op.src).name))


def distinct_ids(ops: list[pl.Op], held: frozenset[str] = frozenset()) -> list[pl.Op]:
    """One source's ops with every kept release on an id of its own."""
    by_id: dict[tuple[str, str], list[int]] = collections.defaultdict(list)
    for i, op in enumerate(ops):
        if op.action in GAME_ACTIONS and op.entry_id:
            by_id[(op.platform, op.entry_id)].append(i)
    taken = {key for key in by_id}
    out = list(ops)
    for (platform, entry_id), indexes in by_id.items():
        if len(indexes) < 2:
            continue
        keeper = _keeper([ops[i] for i in indexes], held)
        for i in indexes:
            op = ops[i]
            if op is keeper:
                continue
            new_id = next((c for c in alternative_ids(Path(op.src).name) if (platform, c) not in taken), "")
            if not new_id:
                out[i] = dataclasses.replace(
                    op,
                    action=pl.ACTION_MANUAL,
                    dst="",
                    reason=f"{platform}/{entry_id} is {Path(keeper.src).name}'s and nothing in the name differs",
                )
                continue
            taken.add((platform, new_id))
            log.info("%s/%s is %s's; %s takes %s", platform, entry_id, Path(keeper.src).name, Path(op.src).name, new_id)
            out[i] = _rename(op, new_id)
    return out


def merge_sources(
    planned: list[tuple[Path, list[pl.Op]]], held: frozenset[str] = frozenset()
) -> list[tuple[Path, list[pl.Op]]]:
    """Two sources of one id are one release: the holder, else the first, publishes it."""
    claims: dict[tuple[str, str], list[pl.Op]] = collections.defaultdict(list)
    for _, ops in planned:
        for op in ops:
            if op.action in GAME_ACTIONS and op.entry_id:
                claims[(op.platform, op.entry_id)].append(op)
    dropped: dict[int, pl.Op] = {}
    for (platform, entry_id), ops in claims.items():
        if len(ops) < 2:
            continue
        holders = [op for op in ops if held_by(op, held)]
        keeper = holders[0] if holders else ops[0]
        for op in ops:
            if op is not keeper:
                log.info("%s/%s from %s is the release %s already gives", platform, entry_id, op.src, keeper.src)
                dropped[id(op)] = dataclasses.replace(
                    op, action=pl.ACTION_SKIP, dst="", reason=f"same release as {keeper.src}"
                )
    if not dropped:
        return planned
    return [(path, [dropped.get(id(op), op) for op in ops]) for path, ops in planned]
