"""Composes scan -> classify -> plan into one call per source payload.

This is the whole read-only half of the importer: given a path, say exactly what
would be written to /Games and why, without touching anything.
"""

from __future__ import annotations

import logging
from collections.abc import Iterable
from pathlib import Path

from ..contract import ENTRY_ID_RE
from . import classify as cl
from . import plan as pl
from . import ps4
from .ids import distinct_ids
from .releases import holding
from .rules import Rules
from .scan import SINGLE_ARCHIVE_EXTS, Source, scan

log = logging.getLogger("gotg-importer")

MODS_DIR = "mods"
MOD_ROLE = "mod"
# Where the game is a directory, so a rar set of one unpacks to a tree named
# by the release rather than to the one file inside it.
TREE_PLATFORMS = frozenset({cl.PLATFORM_XBOX_SERIES})


def _rom_files(source: Source, rules: Rules) -> list[str]:
    """Payload files that look like ROMs — the input to the No-Intro planner."""
    return [name for name in source.files if cl.is_rom_name(name, rules)]


def _scene_inner_name(source: Source, rules: Rules) -> str:
    """The ROM inside a scene release.

    Prefer a copy already unpacked beside the volumes, then the archive's own
    listing. Both name the real ROM; the .rar name would only give a volume.
    """
    for candidates in (source.files, source.archive_members):
        roms = [name for name in candidates if cl.is_rom_name(name, rules)]
        if roms:
            return max(roms, key=len)
    rars = source.with_ext("rar")
    return rars[0] if rars else source.name


def plan_source(
    path: Path | str,
    games_root: Path | str,
    rules: Rules,
    *,
    source: Source | None = None,
    held: frozenset[str] = frozenset(),
) -> list[pl.Op]:
    """Plan every operation for one completed torrent payload.

    `source` is the probe, when the caller already has one. A scan is a
    directory walk and, for a scene release, an `unrar l` per payload — so a
    full import that discovers every path and then plans every path was paying
    for all of that twice, once to decide the payload was a game and again to
    decide what to do with it.
    """
    source = source if source is not None else scan(Path(path))
    verdict = cl.classify(source, rules)
    # `held`: every path a catalog entry names. A set's members are its children.
    prefix = f"{source.path}/"
    inside = frozenset(h[len(prefix) :] for h in held if h.startswith(prefix) and "/" not in h[len(prefix) :])
    with holding(inside):
        ops = distinct_ids(_plan_classified(source, verdict, games_root, rules), held)
    # An archive set is a set here and a single archive per game on the wire.
    handler = cl.HANDLER_SINGLE_ARCHIVE if verdict.handler == cl.HANDLER_ARCHIVE_SET else verdict.handler
    for op in ops:
        # A PS4 payload may hold packages and trees side by side; plan_ps4 says which.
        op.handler = op.handler or handler
    return ops


def _plan_classified(source, verdict, games_root: Path | str, rules: Rules) -> list[pl.Op]:
    games_root = str(games_root).rstrip("/")
    src_dir = str(source.path.parent)

    if verdict.handler == cl.HANDLER_EXCLUDED:
        return [pl.Op(pl.ACTION_SKIP, verdict.platform, str(source.path), "", "", reason=verdict.reason or "excluded")]

    if verdict.handler == cl.HANDLER_MANUAL:
        return [pl.Op(pl.ACTION_MANUAL, verdict.platform, str(source.path), "", "", reason=verdict.reason)]

    if not verdict.platform:
        # Without a platform there is no valid destination, and guessing one files
        # the game where the client would hand it to the wrong emulator.
        return [
            pl.Op(
                pl.ACTION_MANUAL,
                "",
                str(source.path),
                "",
                "",
                reason=verdict.reason or f"no platform for handler {verdict.handler!r}",
            )
        ]

    if verdict.platform == "ps4" and source.ps4:
        return [ps4.plan_ps4(games_root, str(source.path), m) for m in source.ps4]

    if verdict.handler == cl.HANDLER_WIIU_DECRYPTED:
        return [pl.plan_wiiu_decrypted(games_root, src_dir, source.name)]

    if verdict.handler == cl.HANDLER_WIIU_NUS:
        return [pl.plan_wiiu_nus(games_root, src_dir, source.name)]

    if verdict.handler == cl.HANDLER_XBOX_SERIES_DUMP:
        return [_plan_tree(verdict.platform, games_root, src_dir, source.name, pl.ACTION_ARCHIVE)]

    if verdict.handler == cl.HANDLER_SCENE_ARCHIVE and verdict.platform in TREE_PLATFORMS:
        return [_plan_tree(verdict.platform, games_root, src_dir, source.name, pl.ACTION_EXTRACT)]

    if verdict.handler == cl.HANDLER_SCENE_ARCHIVE:
        region = rules.region_for_release(source.name)
        return [
            pl.plan_scene_archive(
                verdict.platform, games_root, src_dir, source.name, _scene_inner_name(source, rules), region
            )
        ]

    if verdict.handler == cl.HANDLER_SINGLE_ARCHIVE:
        # The game inside is what matters; the archive is only how it travelled.
        # The target format comes from the rules, so a platform whose emulator
        # wants something else gets a conversion rather than a bare unpack.
        inner = next(
            (m for m in source.archive_members if cl.is_rom_name(m, rules)),
            "",
        )
        return [
            pl.plan_single_archive(
                verdict.platform,
                games_root,
                str(source.path),
                inner,
                target_ext=rules.target_for(verdict.platform).ext,
            )
        ]

    if verdict.handler == cl.HANDLER_NO_INTRO_SET:
        return _plan_loose(verdict.platform, games_root, str(source.path), _rom_files(source, rules), True)

    if verdict.handler == cl.HANDLER_ARCHIVE_SET:
        # A zip is an archive here by declaration: the set is named in dat_dirs.
        archives = [name for name in source.files if cl._ext(name) in (*SINGLE_ARCHIVE_EXTS, "zip")]
        return pl.plan_archive_set(
            verdict.platform, games_root, str(source.path), archives, rules.target_for(verdict.platform).ext
        )

    if verdict.handler == cl.HANDLER_SINGLE_FILE:
        # A single deliberately-downloaded game: keep it even if it is a demo or
        # prototype, so no 1G1R curation here.
        if source.is_dir:
            return _plan_loose(verdict.platform, games_root, str(source.path), _rom_files(source, rules), False)
        return _plan_loose(verdict.platform, games_root, src_dir, [source.name], False)

    return [
        pl.Op(
            pl.ACTION_MANUAL, verdict.platform, str(source.path), "", "", reason=f"unknown handler {verdict.handler!r}"
        )
    ]


def _plan_tree(platform: str, games_root: str, src_dir: str, dir_name: str, action: str) -> pl.Op:
    """A game that is a directory, named by the source directory it arrives in.

    Nothing is written here. As ``archive`` the catalog names the tree's own
    files; as ``extract`` it names the rar volumes, and the client unpacks them.
    """
    parsed = pl.parse(dir_name)
    src = f"{src_dir}/{dir_name}"
    title = pl._display_title(parsed)
    if not parsed.valid:
        return pl.Op(
            pl.ACTION_MANUAL, platform, src, "", parsed.entry_id, title=title, reason="invalid/low-confidence id"
        )
    dst = f"{games_root}/{platform}/{parsed.entry_id}"
    return pl.Op(action, platform, src, dst, parsed.entry_id, title=title, type="dir")


def _plan_loose(
    platform: str, games_root: Path | str, src_dir: str, filenames: list[str], one_g_one_r: bool
) -> list[pl.Op]:
    """Loose ROMs, with a platform's tagged updates and DLC attached rather than imported.

    An update shares its base's slug, so left in the set it would compete with the
    base for the 1G1R pick instead of attaching to it.
    """
    extras: list[pl.Op] = []
    games: list[str] = []
    for name in filenames:
        op = pl.plan_extra(platform, f"{src_dir}/{name}", name) if platform in pl.EXTRAS_PLATFORMS else None
        if op is None:
            games.append(name)
        else:
            extras.append(op)
    games_ops = pl.plan_no_intro_set(platform, games_root, src_dir, games, one_g_one_r=one_g_one_r) if games else []
    return games_ops + extras


def mod_platforms(games_root: Path | str) -> list[str]:
    """The platforms under the games root that have a hand-placed ``mods/`` tree.

    Read from the tree rather than listed here: which consoles have mods is
    whatever a person put on the server, and a list in code would have to be
    edited for each one.
    """
    root = Path(games_root)
    if not root.is_dir():
        return []
    return sorted(p.name for p in root.iterdir() if (p / MODS_DIR).is_dir())


def _visible_dirs(parent: Path) -> list[Path]:
    return [p for p in sorted(parent.iterdir()) if p.is_dir() and not p.name.startswith(".")]


def plan_mods(games_root: Path | str, platforms: Iterable[str]) -> list[pl.Op]:
    """One attach per hand-placed mod release: ``<platform>/mods/<base-id>/<release>/``.

    Mods are not downloads the importer can find, so a person puts them on the
    server the way they put keys, and this only reads. Each release becomes
    ``extras/mod_<release>/<file>`` on its base game, the same slot an update
    or DLC takes, so the client installs and tops it up through one path.

    There is no platform gate (``plan.EXTRAS_PLATFORMS`` guards the attaches the
    importer *guesses* at, from release names): placing the directory is the
    decision, and a console whose environment cannot take extras says so when
    the client installs it. A directory that cannot be a release -- no files, a
    dot name, a base that is no id -- is logged and passed over, never an error:
    a half-copied tree must not stop the import of the library.
    """
    ops: list[pl.Op] = []
    for platform in platforms:
        mods = Path(games_root) / platform / MODS_DIR
        if not mods.is_dir():
            continue
        for base in sorted(mods.iterdir()):
            if not base.is_dir():
                continue
            if base.name.startswith(".") or not ENTRY_ID_RE.match(base.name):
                log.info("mods: %s is not a game id, skipping %s", base.name, base)
                continue
            for release in _visible_dirs(base):
                if not any(f.is_file() for f in release.iterdir()):
                    log.info("mods: %s holds no files, skipping", release)
                    continue
                ops.append(
                    pl.Op(
                        pl.ACTION_ATTACH,
                        platform,
                        str(release),
                        "",
                        base.name,
                        title=base.name,
                        reason=f"{MOD_ROLE} {release.name} for {base.name}",
                        type="dir",
                        role=MOD_ROLE,
                        version="",
                    )
                )
    return ops
