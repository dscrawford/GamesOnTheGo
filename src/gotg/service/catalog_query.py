"""Search, filter, sort and paginate the catalog for a browser.

Pure functions over the games of `CatalogStore.view()`, so the HTTP layer only
parses a query string. A request with none of these parameters keeps the
original unpaginated reply (older clients and Nix fetches depend on it).
"""

from __future__ import annotations

import urllib.parse

DEFAULT_LIMIT = 50
MAX_LIMIT = 500
SORTS = {"title": "title", "id": "id", "size": "size_bytes", "platform": "platform"}
# Parameters that switch /catalog into its paged form.
PAGED_PARAMS = frozenset(
    {
        "limit",
        "offset",
        "q",
        "platform",
        "region",
        "handler",
        "sort",
        "order",
        "min_size",
        "max_size",
        "facets",
        "group",
    }
)
REGION_NAMES = {"usa": "USA", "world": "World", "eur": "Europe", "jpn": "Japan"}
# The release a group offers first is English when there is one.
_REGION_ORDER = ["usa", "world", "eur", "jpn"]


def region_of(game_id: str) -> str:
    """The region prefix of an entry id (`usa.zelda` -> `usa`)."""
    return game_id.partition(".")[0]


def _revision_label(revision: str) -> str:
    """`rev1` -> `Rev 1`, `v1_1` -> `v1.1`, as No-Intro names them."""
    tail = revision.removeprefix("rev").replace("_", ".")
    if tail == revision.replace("_", "."):
        return tail
    return f"Rev {tail.upper() if tail.isalpha() else tail}"


def _rank(game: dict, native: frozenset[tuple[str, str]]) -> tuple:
    """Native port first, then English, then the latest revision."""
    region = region_of(game["id"])
    languages = game.get("languages", "").split(",") if game.get("languages") else []
    english = region in ("usa", "world") or "En" in languages
    order = _REGION_ORDER.index(region) if region in _REGION_ORDER else len(_REGION_ORDER)
    digits = "".join(c for c in game.get("revision", "") if c.isdigit())
    return ((game["platform"], game["id"]) not in native, not english, order, -int(digits or 0), game["id"])


def annotate(games: list[dict], native: frozenset[tuple[str, str]] = frozenset()) -> list[dict]:
    """Each game with its `release` label, its `release_rank` in its group, and whether it is `preferred` (rank 0).

    A group is one game in every region and revision the catalog has; the
    preferred one is what a browser shows and plays unless somebody picks another."""
    groups: dict[tuple[str, str], list[dict]] = {}
    for game in games:
        groups.setdefault((game["platform"], game.get("group") or game["id"].partition(".")[2]), []).append(game)
    out = {}
    for members in groups.values():
        members = sorted(members, key=lambda g: _rank(g, native))
        titles = {g["title"] for g in members}
        for i, game in enumerate(members):
            region = region_of(game["id"])
            parts = [REGION_NAMES.get(region, region)]
            if game.get("languages") and region not in ("usa", "jpn"):
                parts[0] += f" ({game['languages']})"
            if game.get("revision"):
                parts.append(_revision_label(game["revision"]))
            if (game["platform"], game["id"]) in native:
                parts.append("native")
            label = " · ".join(parts)
            if len(titles) > 1 and game["title"] != members[0]["title"]:
                label = f"{label} — {game['title']}"
            out[(game["platform"], game["id"])] = {**game, "release": label, "preferred": i == 0, "release_rank": i}
    return [out[(g["platform"], g["id"])] for g in games]


def parse_query(raw: str) -> dict[str, list[str]]:
    return urllib.parse.parse_qs(raw, keep_blank_values=False)


def is_paged(params: dict[str, list[str]]) -> bool:
    return bool(PAGED_PARAMS & params.keys())


def _int(params: dict[str, list[str]], name: str, default: int, low: int, high: int | None = None) -> int:
    if name not in params:
        return default
    try:
        value = int(params[name][-1])
    except ValueError:
        raise ValueError(f"{name} must be an integer") from None
    if value < low or (high is not None and value > high):
        bound = f"between {low} and {high}" if high is not None else f"at least {low}"
        raise ValueError(f"{name} must be {bound}")
    return value


def _multi(params: dict[str, list[str]], name: str) -> set[str]:
    """Repeated or comma-separated values, lower-cased."""
    return {v.strip().lower() for raw in params.get(name, []) for v in raw.split(",") if v.strip()}


def summarize(game: dict) -> dict:
    """The game plus the fields a list view wants without summing files itself."""
    files = game.get("files", [])
    return {
        **game,
        "region": region_of(game["id"]),
        "file_count": len(files),
        "size_bytes": sum(f.get("size_bytes") or 0 for f in files),
    }


def select(games: list[dict], params: dict[str, list[str]]) -> dict:
    """The paged reply: `{games, total, offset, limit, [facets]}`.

    Raises ValueError (a 400 at the door) for a parameter that cannot be used.
    """
    limit = _int(params, "limit", DEFAULT_LIMIT, 1, MAX_LIMIT)
    offset = _int(params, "offset", 0, 0)
    min_size = _int(params, "min_size", 0, 0)
    max_size = _int(params, "max_size", -1, 0) if "max_size" in params else None
    sort = params.get("sort", ["title"])[-1]
    if sort not in SORTS:
        raise ValueError(f"sort must be one of {', '.join(sorted(SORTS))}")
    order = params.get("order", ["asc"])[-1]
    if order not in ("asc", "desc"):
        raise ValueError("order must be asc or desc")

    platforms, regions, handlers = _multi(params, "platform"), _multi(params, "region"), _multi(params, "handler")
    needle = params["q"][-1].strip().lower() if "q" in params else ""

    rows = [summarize(g) for g in games]
    if params.get("group", ["0"])[-1] in ("1", "true"):
        rows = _grouped(rows)
    facets = {
        "platform": _count(rows, "platform"),
        "region": _count(rows, "region"),
        "handler": _count(rows, "handler"),
    }

    def keep(game: dict) -> bool:
        if platforms and game["platform"] not in platforms:
            return False
        if regions and not (game.get("_regions") or {game["region"]}) & regions:
            return False
        if handlers and game["handler"] not in handlers:
            return False
        if game["size_bytes"] < min_size or (max_size is not None and game["size_bytes"] > max_size):
            return False
        haystack = game.get("_search") or f"{game['title']} {game['id']}"
        return not needle or all(t in haystack.lower() for t in needle.split())

    matched = [{k: v for k, v in g.items() if not k.startswith("_")} for g in rows if keep(g)]
    key = SORTS[sort]
    matched.sort(
        key=lambda g: (str(g[key]).lower() if key != "size_bytes" else g[key], g["platform"], g["id"]),
        reverse=order == "desc",
    )
    reply = {
        "version": 2,
        "total": len(matched),
        "offset": offset,
        "limit": limit,
        "games": matched[offset : offset + limit],
    }
    if params.get("facets", ["0"])[-1] in ("1", "true"):
        reply["facets"] = facets
    return reply


def _grouped(rows: list[dict]) -> list[dict]:
    """One row per game: its preferred release, carrying every release as `releases`.

    A search or filter then matches the game when it matches any release, so
    "Defi au Tetris Magique" still finds Magical Tetris Challenge."""
    groups: dict[tuple[str, str], list[dict]] = {}
    for row in rows:
        groups.setdefault((row["platform"], row.get("group") or row["id"]), []).append(row)
    out = []
    for members in groups.values():
        head = next((m for m in members if m.get("preferred")), members[0])
        releases = [
            {k: m[k] for k in ("id", "title", "region", "revision", "languages", "release", "preferred") if k in m}
            for m in sorted(members, key=lambda m: (m is not head, m.get("release_rank", 0)))
        ]
        search = " ".join(f"{m['title']} {m['id']}" for m in members)
        out.append({**head, "releases": releases, "_search": search, "_regions": {m["region"] for m in members}})
    return out


def _count(rows: list[dict], field: str) -> dict[str, int]:
    counts: dict[str, int] = {}
    for row in rows:
        counts[row[field]] = counts.get(row[field], 0) + 1
    return dict(sorted(counts.items()))
