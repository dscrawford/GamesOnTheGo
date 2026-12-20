#!/usr/bin/env python3
"""Artwork from libretro-thumbnails, which needs no API key.

SteamGridDB is the better source when you have a key and it has the game, but
it needs a key, and Nintendo has had a good deal of Switch-era artwork taken
down from it. This is the fallback: a plain HTTP server of PNGs, no
registration, keyed by No-Intro filenames — which is how this library is
already named, so matching a catalog title to one is tractable.

There is no API. The Apache directory index *is* the search, so finding a game
means fetching the list of names for its system and matching against it. That
list is a few hundred kilobytes, so it is cached on disk.

That server is a copy of the libretro-thumbnails GitHub organisation, one
repository per system, and when it does not answer (2026-12-17: a 404 for every
listing and every box) the same pictures come from there: the listing from the
git tree, the box from raw.githubusercontent.com. The names are the same files'
names; what differs is the repository's ("Nintendo - Game Boy" is
Nintendo_-_Game_Boy), and that git keeps a duplicate box as a symlink, which
raw.githubusercontent.com serves as the name of its target rather than a PNG.

Three things make the matching work, and all three were checked against the
live index rather than assumed:

  * No-Intro moves the article to the end — "Legend of Zelda, The - Majora's
    Mask" — so articles are dropped from both sides rather than reordered.
  * Region and revision live in parentheses, so those are stripped for
    comparison and read back afterwards to choose between the releases that
    remain.
  * The id already carries the region: usa.legend_of_zelda_majoras_mask. That
    is a better signal than anything in the title, and it is free.

Only the standard library.
"""

from __future__ import annotations

import gzip
import html
import json
import os
import posixpath
import re
import struct
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

DEFAULT_BASE_URL = "https://thumbnails.libretro.com"
GITHUB_API = "https://api.github.com"
GITHUB_RAW = "https://raw.githubusercontent.com"
GITHUB_ORG = "libretro-thumbnails"
GITHUB_BRANCH = "master"

# Identify ourselves. libretro's server does not insist, but SteamGridDB's
# Cloudflare does — a 403 for the default python agent — and there is no reason
# for the two sources to differ about basic manners.
USER_AGENT = "gotg/0.1.0"

# The four folders every system has. The Steam name each becomes is decided
# later for box art, which is the only one whose shape varies.
BOXARTS, LOGOS, SNAPS, TITLES = (
    "Named_Boxarts",
    "Named_Logos",
    "Named_Snaps",
    "Named_Titles",
)

# The id's region prefix -> what No-Intro calls that region.
REGIONS = {
    "usa": "usa",
    "eur": "europe",
    "jpn": "japan",
    "world": "world",
    "aus": "australia",
}

# Releases that are not the one somebody means by the game's name.
ASIDES = (
    "beta",
    "debug",
    "demo",
    "proto",
    "sample",
    "kiosk",
    "virtual console",
    "gamecube",
    "aftermarket",
    "unl",
    "pirate",
)

ARTICLES = {"the", "a", "an"}

# A catalog title that is an entry id, which the importer uses when it has no title.
ENTRY_ID = re.compile(r"^[a-z]+\.[a-z0-9_]+$")
# "2in1 - ", "2 in 1: ", "3-in-1 ": what leads a compilation's own name.
COMPILATION = re.compile(r"^\d+\s*-?\s*in\s*-?\s*1\b\s*[-:]?\s*", re.I)

INDEX_TTL = 7 * 24 * 60 * 60  # a week; new box art is not urgent
TIMEOUT = 20


def _get(url: str, accept: str | None = None) -> bytes:
    headers = {"User-Agent": USER_AGENT}
    if accept:
        headers["Accept"] = accept
    request = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:  # noqa: S310
        body = response.read()
        # Some proxies compress whether or not it was asked for.
        if response.headers.get("Content-Encoding") == "gzip":
            body = gzip.decompress(body)
        return body


def github_api() -> str:
    """Where the trees API is; the tests stand a mock in for it."""
    return os.environ.get("GOTG_LIBRETRO_GITHUB_API") or GITHUB_API


def github_raw() -> str:
    return os.environ.get("GOTG_LIBRETRO_GITHUB_RAW") or GITHUB_RAW


def repository(system: str) -> str:
    """The GitHub repository a system's thumbnails are kept in."""
    return system.replace(" ", "_")


def normalize(name: str) -> str:
    """A name reduced to what two sources can be expected to agree on.

    Parentheses and brackets carry region, revision and language, none of which
    the catalog title has; articles are dropped rather than reordered because
    No-Intro moves them to the end and gotg's titles drop them entirely.
    """
    name = re.sub(r"\([^)]*\)|\[[^]]*\]", " ", name)
    # libretro files "Mario & Luigi" as "Mario _ Luigi" (& is not allowed in
    # its names); without this ~1000 boxes across nds/ps2/psx/gba/3ds never match.
    name = re.sub(r"\s_\s", " & ", name)
    name = name.lower().replace("&", " and ")
    name = re.sub(r"[^a-z0-9]+", " ", name)
    return " ".join(w for w in name.split() if w not in ARTICLES)


def rank(name: str, region: str) -> int:
    """How much this release looks like the one somebody means.

    Higher is better. Every candidate has already matched on name, so this is
    only choosing between releases of the same game.
    """
    tags = [t.lower() for t in re.findall(r"\(([^)]*)\)", name)]
    blob = " ".join(tags)
    score = 0
    if region and region in blob:
        score += 100
    elif region == "world" and ("usa" in blob or "world" in blob):
        # A gotg "world." id is a multi-region release, which No-Intro usually
        # files as "(Japan, USA)" or "(World)" rather than "(World)" alone.
        # Without this, Super Metroid takes the PAL box on a tie.
        score += 80
    elif "world" in blob:
        score += 50
    score -= 40 * sum(aside in blob for aside in ASIDES)
    # Fewest parenthesised qualifiers wins the tie: the plainest release of a
    # game is the one its box art belongs to.
    score -= len(tags)
    return score


def region_of(game_id: str) -> str:
    """The region the id already declares, if it declares one."""
    prefix = game_id.split(".")[0] if "." in game_id else ""
    return REGIONS.get(prefix, "")


def parse_index(body: str) -> list[str]:
    """The .png names out of an Apache directory listing.

    Percent-decoded and HTML-unescaped, in that order — Apache emits the href
    percent-encoded and the link text escaped, and a name like
    "Bomberman 64 - The Second Attack! (USA)" needs both undone to match.
    """
    names = []
    for match in re.finditer(r'<a href="([^"]+\.png)"', body):
        names.append(urllib.parse.unquote(html.unescape(match.group(1)))[:-4])
    return names


def server_index(base_url: str, system: str) -> list[str]:
    url = f"{base_url}/{urllib.parse.quote(system)}/{BOXARTS}/"
    names = parse_index(_get(url).decode("utf-8", "replace"))
    if not names:
        # Every system has thousands; an empty page is the server having a bad
        # day (seen 2026-12), and read as "no match" it became permanent misses.
        raise ValueError(f"{system} listed no names")
    return names


def github_index(system: str) -> list[str]:
    """The box names from the git tree: one request, all of them.

    The contents API stops at 1000 entries, and a recursive tree of the whole
    repository is four folders' worth; the tree of the one folder is neither.
    Unauthenticated that is 60 requests an hour, and there is one per system
    per week, because the result is cached like the server's.
    """
    tree_ish = urllib.parse.quote(f"{GITHUB_BRANCH}:{BOXARTS}")
    url = f"{github_api()}/repos/{GITHUB_ORG}/{repository(system)}/git/trees/{tree_ish}"
    tree = json.loads(_get(url, accept="application/vnd.github+json"))
    if tree.get("truncated"):
        # A partial list would make the rest of the system look like misses.
        raise ValueError(f"GitHub truncated the {system} tree")
    names = [e["path"][:-4] for e in tree.get("tree", []) if e.get("path", "").endswith(".png")]
    if not names:
        raise ValueError(f"{system} listed no names on GitHub")
    return names


def load_index(base_url: str, system: str, cache_dir: Path | None) -> list[str]:
    """The names for one system, from disk when it was fetched recently.

    From the thumbnails server, or GitHub when the server does not answer.
    Both failing raises, which the warmer reads as "ask again next run".
    """
    cache = None
    if cache_dir is not None:
        cache = cache_dir / (re.sub(r"[^A-Za-z0-9]+", "_", system) + ".txt")
        if cache.exists() and time.time() - cache.stat().st_mtime < INDEX_TTL:
            return cache.read_text().splitlines()

    try:
        names = server_index(base_url, system)
    except (urllib.error.URLError, OSError, ValueError) as server_error:
        try:
            names = github_index(system)
        except (urllib.error.URLError, OSError, ValueError) as github_error:
            raise OSError(f"{server_error}; GitHub: {github_error}") from github_error

    if cache is not None and names:
        cache.parent.mkdir(parents=True, exist_ok=True)
        cache.write_text("\n".join(names))
    return names


def main_title(name: str) -> str:
    """The title before its subtitle: "Boku wa Koukuu Kanseikan - Airport Hero 3D" -> "Boku wa Koukuu Kanseikan"."""
    return re.split(r"\s+-\s+|:\s+", re.sub(r"\([^)]*\)|\[[^]]*\]", " ", name).strip(), maxsplit=1)[0]


def alternate_titles(title: str, game_id: str = "") -> list[str]:
    """The names worth asking for when the title itself finds nothing, best first.

    A compilation is filed under its first game as often as under its own
    name ("2in1 - Life with Horses 3D + My Baby Pet Hotel 3D"), and a catalog
    row the importer could not title carries its id as the title.
    """
    out = [title]
    if ENTRY_ID.match(title) or title == game_id:
        words = title.split(".", 1)[-1]
        out.append(re.sub(r"_(rev\d+|v\d+(_\d+)*)$", "", words).replace("_", " "))
    rest = COMPILATION.sub("", title)
    if " + " in rest:
        first = rest.split(" + ", 1)[0].strip()
        out.append(first)
        # "Horses 3D - My Foal 3D + ...": the series name leads the first game's.
        out.append(re.split(r"\s+-\s+", first)[-1])
    seen: set[str] = set()
    return [t for t in out if t and not (normalize(t) in seen or seen.add(normalize(t)))]


def find(names: list[str], title: str, game_id: str, aliases: tuple[str, ...] | list[str] = ()) -> str | None:
    """The best release whose name matches this title, or nothing.

    The title first, then each alias, then by the title without its subtitle,
    which is where romanized Japanese names drift. That last only when it names
    one game ("Boku wa Koukuu Kanseikan" is three boxes), and never a release
    with no subtitle for a title that has one: "Tetris - Axis" is not "Tetris".
    A wrong picture is worse than none.
    """
    region = region_of(game_id)
    for wanted in (normalize(t) for t in (title, *aliases)):
        candidates = [n for n in names if normalize(n) == wanted]
        if candidates:
            return max(candidates, key=lambda n: rank(n, region))
    short = normalize(main_title(title))
    if not short:
        return None
    subtitled = normalize(title) != short
    candidates = [n for n in names if normalize(main_title(n)) == short and (not subtitled or normalize(n) != short)]
    if candidates and len({normalize(n) for n in candidates}) == 1:
        return max(candidates, key=lambda n: rank(n, region))
    return None


def png_size(body: bytes) -> tuple[int, int] | None:
    """Width and height out of a PNG header, or nothing if it is not one."""
    if len(body) < 24 or not body.startswith(b"\x89PNG\r\n\x1a\n"):
        return None
    width, height = struct.unpack(">II", body[16:24])
    return width, height


def github_file(system: str, path: str) -> bytes:
    """One picture from raw.githubusercontent.com, following symlinks.

    git keeps a duplicate box as a symlink, and raw serves a symlink as the
    path it points at: "Brain Drain (Japan) (SGB Enhanced).png", 48 bytes of
    text where the PNG should be. 3528 of the 10864 DS boxes are links.
    """
    for _ in range(4):
        repo = urllib.parse.quote(repository(system))
        body = _get(f"{github_raw()}/{GITHUB_ORG}/{repo}/{GITHUB_BRANCH}/{urllib.parse.quote(path)}")
        if png_size(body) or len(body) > 1024 or not body.endswith(b".png"):
            return body
        path = posixpath.normpath(posixpath.join(posixpath.dirname(path), body.decode("utf-8", "replace").strip()))
    raise OSError(f"{path}: too many symlinks")


def fetch(
    base_url: str,
    system: str,
    matched: str,
    kinds: tuple[str, ...] = (BOXARTS, LOGOS, SNAPS, TITLES),
) -> dict[str, bytes]:
    """The bytes of each kind that exists for this release, from the server or
    else from GitHub."""
    out: dict[str, bytes] = {}
    for kind in kinds:
        url = "{}/{}/{}/{}.png".format(
            base_url,
            urllib.parse.quote(system),
            kind,
            urllib.parse.quote(matched),
        )
        try:
            out[kind] = _get(url)
            continue
        except (urllib.error.URLError, OSError):
            pass
        try:
            out[kind] = github_file(system, f"{kind}/{matched}.png")
        except (urllib.error.URLError, OSError):
            # One missing picture is not a reason to abandon the others.
            continue
    return out


def plan(images: dict[str, bytes]) -> dict[str, bytes]:
    """Which Steam artwork kind each picture should become.

    Box art is the interesting one: a cartridge box is landscape and belongs in
    the wide capsule, a disc case is portrait and belongs in the library tile.
    Filing a 512x357 N64 box as a 600x900 tile would pillarbox it down the
    middle of the library, so the shape decides rather than the platform.
    """
    chosen: dict[str, bytes] = {}

    box = images.get(BOXARTS)
    if box:
        size = png_size(box)
        portrait = size is not None and size[1] > size[0]
        chosen["grids_portrait" if portrait else "grids"] = box

    if LOGOS in images:
        chosen["logos"] = images[LOGOS]
    # A screenshot is the closest thing here to a hero banner; the title screen
    # is the fallback, being the same shape and usually less representative.
    for kind in (SNAPS, TITLES):
        if kind in images:
            chosen["heroes"] = images[kind]
            break
    return chosen


def artwork(
    base_url: str,
    playlists: dict[str, str],
    platform: str,
    title: str,
    game_id: str,
    cache_dir: Path | None = None,
    aliases: tuple[str, ...] | list[str] = (),
) -> tuple[dict[str, bytes], dict]:
    """Everything libretro has for one game, and why if it has nothing.

    Never raises: a shortcut with no picture is a working shortcut, and a
    failed download that took the shortcut with it would not be.
    """
    system = playlists.get(platform)
    if not system:
        return {}, {"skipped": f"libretro has no thumbnails for {platform}"}

    try:
        names = load_index(base_url, system, cache_dir)
    except (urllib.error.URLError, OSError, ValueError) as error:
        return {}, {"skipped": f"libretro unreachable: {error}"}

    matched = find(names, title, game_id, aliases)
    if not matched:
        return {}, {"skipped": "no match", "system": system}

    images = fetch(base_url, system, matched)
    note = {"matched": matched, "system": system}
    if BOXARTS not in images:
        # Listed but not downloaded is a failed download, not "no art": the
        # warmer would otherwise write it down as a miss for good.
        note["skipped"] = f"libretro unreachable: the box for {matched} did not download from the server or GitHub"
    return plan(images), note


def load_playlists(path: Path) -> dict[str, str]:
    return json.loads(path.read_text()).get("playlists", {})
