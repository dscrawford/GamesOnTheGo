"""Mods made from catalog ROMs, made here for the browser player by each variant's own recipe.

nix/play-recipes.nix writes the recipes into GOTG_PLAY_RECIPES_DIR: the
variant's launcher preLaunch, runnable as `<recipe> <state> <target>`, and
`{out, requires}` beside it. Only a service with the catalog can run one; the
result is zipped and cached under GOTG_PLAY_BUILDS_DIR, keyed by the recipe
and the sha256 of every ROM it read, so a new dump or a new patch makes a new
build and nothing else does.
"""

from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import subprocess
import tempfile
import threading
import zipfile
from dataclasses import dataclass
from pathlib import Path

from ..catalog import CatalogStore

GAME_RE = re.compile(r"^([a-z0-9]+)/([a-z0-9]+\.[a-z0-9_]+)$")
# Smash Remix takes seconds; the combos read three ROMs. Far past either.
TIMEOUT = 600


class BuildError(Exception):
    """A recipe that could not run, or ran and refused; the message is the person's."""


@dataclass(frozen=True)
class Recipe:
    script: Path
    out: str
    requires: tuple[str, ...]


@dataclass(frozen=True)
class Built:
    path: Path
    name: str
    sha256: str
    size_bytes: int


def env_name(game: str) -> str:
    """$GOTG_GAME_<PLATFORM>_<ID>, as the launcher names a required game (lib.nix, requiresVar)."""
    return "GOTG_GAME_" + re.sub(r"[^A-Za-z0-9]", "_", game).upper()


def recipe(recipes_dir: Path | None, platform: str, game_id: str, variant: str) -> Recipe | None:
    if recipes_dir is None:
        return None
    script = recipes_dir / platform / f"{game_id}.{variant}"
    try:
        meta = json.loads((script.parent / f"{script.name}.json").read_text())
    except (OSError, ValueError):
        return None
    if not script.is_file():
        return None
    requires = tuple(r for r in meta.get("requires", []) if GAME_RE.match(r))
    return Recipe(script=script, out=str(meta["out"]), requires=requires)


def pick(files: list[dict], exts: tuple[str, ...]) -> dict | None:
    """The file the launcher would be handed: a ROM by the platform's order, else a zip, else a lone file."""
    for wanted in (*exts, ".zip"):
        for f in files:
            if f["name"].lower().endswith(wanted):
                return f
    return files[0] if len(files) == 1 else None


class PlayBuilds:
    def __init__(self, recipes_dir: Path, cache_dir: Path, catalog: CatalogStore):
        self.recipes_dir, self.cache_dir, self.catalog = recipes_dir, cache_dir, catalog
        self._locks: dict[str, threading.Lock] = {}
        self._guard = threading.Lock()

    def _source(self, platform: str, game_id: str, exts: tuple[str, ...]) -> tuple[dict, object]:
        listed = self.catalog.members(platform, game_id)
        if not listed:
            raise BuildError(f"the library has no {platform}/{game_id}")
        chosen = pick([meta for meta, _ in listed], exts)
        if chosen is None:
            raise BuildError(f"{platform}/{game_id} has no one ROM file to build from")
        opener = next(o for meta, o in listed if meta is chosen)
        return chosen, opener

    def build(self, platform: str, game_id: str, variant: str, exts: tuple[str, ...]) -> Built | None:
        """The finished, zipped ROM, made now if it is not made yet; None for no such recipe."""
        found = recipe(self.recipes_dir, platform, game_id, variant)
        if found is None:
            return None
        games = [(f"{platform}/{game_id}", None)] + [(r, env_name(r)) for r in found.requires]
        sources = []
        for game, var in games:
            p, g = game.split("/")
            meta, opener = self._source(p, g, exts if p == platform else ())
            sources.append((meta, opener, var))
        key = hashlib.sha256(
            "\n".join(
                [os.path.realpath(found.script)]
                + [m.get("sha256") or f"{m['name']}:{m['size_bytes']}:{m['mtime']}" for m, _, _ in sources]
            ).encode()
        ).hexdigest()[:32]
        stem = f"{game_id}.{variant}"
        directory = self.cache_dir / platform / stem
        zipped = directory / f"{key}.zip"
        with self._guard:
            lock = self._locks.setdefault(f"{platform}/{stem}", threading.Lock())
        with lock:
            if not zipped.is_file():
                self._make(found, sources, directory, zipped, stem + Path(found.out).suffix)
            meta = json.loads((directory / f"{key}.json").read_text())
        return Built(path=zipped, name=f"{stem}.zip", sha256=meta["sha256"], size_bytes=meta["size_bytes"])

    def _make(self, found: Recipe, sources: list, directory: Path, zipped: Path, member: str) -> None:
        directory.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=directory, prefix="work.") as work:
            work_dir = Path(work)
            env = {"PATH": os.environ.get("PATH", "/usr/bin:/bin"), "HOME": str(work_dir), "LC_ALL": "C.UTF-8"}
            target = ""
            for i, (meta, opener, var) in enumerate(sources):
                # Copied out of the library by fd, so a recipe sees no path a torrent can retarget.
                fd = opener()
                if fd is None:
                    raise BuildError(f"{meta['name']} is in the catalog but gone from the disk")
                copy = work_dir / "in" / str(i) / Path(meta["name"]).name
                copy.parent.mkdir(parents=True)
                with os.fdopen(fd, "rb") as src, copy.open("wb") as dst:
                    shutil.copyfileobj(src, dst, 1 << 20)
                if var is None:
                    target = str(copy)
                else:
                    env[var] = str(copy)
            state = work_dir / "state"
            state.mkdir()
            try:
                run = subprocess.run(  # noqa: S603 — a recipe from the image's own store
                    [str(found.script), str(state), target],
                    env=env, cwd=work_dir, capture_output=True, text=True, timeout=TIMEOUT, check=False,
                )  # fmt: skip
            except subprocess.TimeoutExpired as e:
                raise BuildError(f"the recipe ran past {TIMEOUT}s") from e
            out = state / found.out
            if run.returncode != 0 or not out.is_file():
                # The recipe names the copies it was handed; the person knows the catalog's names.
                inputs = re.escape(str(work_dir / "in")) + r"/\d+/"
                said = [re.sub(inputs, "", line) for line in run.stderr.splitlines() if line.strip()]
                raise BuildError(said[-1] if said else f"the recipe exited {run.returncode} with no ROM")
            part = zipped.with_suffix(".part")
            with zipfile.ZipFile(part, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
                z.write(out, member)
            with part.open("rb") as f:
                sha256 = hashlib.file_digest(f, "sha256").hexdigest()
            size = part.stat().st_size
        (directory / f"{zipped.stem}.json").write_text(json.dumps({"sha256": sha256, "size_bytes": size}))
        part.replace(zipped)
        # One build per variant is kept: the one the current ROMs and recipe make.
        for old in directory.iterdir():
            if old.is_file() and old.stem != zipped.stem:
                old.unlink(missing_ok=True)
