"""The Windows runtimes a game's zip can carry: what a mod needs beside the game files.

Built from the flake into the image (nix/windows/runtimes.nix), read-only:

    <root>/xboxseries/world.grand_theft_auto_vi/darner/runtime.json
    <root>/xboxseries/world.grand_theft_auto_vi/darner/files/darner.exe

runtime.json names each file with its size and sha256; a file that is not
that size is refused, since the zip's length is promised from it.
"""

from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass
from pathlib import Path

from .contract import ENTRY_ID_RE, PLATFORM_RE

VARIANT_RE = re.compile(r"^[a-z0-9][a-z0-9_-]*$")
# One plain name in the game's folder: no separator, nothing hidden.
FILE_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9 ._-]{0,63}$")
SHA_RE = re.compile(r"^[0-9a-f]{64}$")


@dataclass(frozen=True)
class RuntimeFile:
    name: str
    size: int
    path: Path
    sha256: str | None = None


@dataclass(frozen=True)
class Runtime:
    name: str  # what the mod goes by: "Darner"
    script: str
    files: tuple[RuntimeFile, ...]

    @property
    def size(self) -> int:
        return sum(f.size for f in self.files)

    def describe(self) -> dict:
        """What /ports says of it, for the Download button's label."""
        return {
            "name": self.name,
            "script": self.script,
            "size": self.size,
            "files": [{"name": f.name, "size": f.size} for f in self.files],
        }


def find(root: Path | None, platform: str, game_id: str, variant: str) -> Runtime | None:
    """The variant's runtime, or None when it has none (or the tree says something malformed)."""
    if root is None or not (PLATFORM_RE.match(platform) and ENTRY_ID_RE.match(game_id) and VARIANT_RE.match(variant)):
        return None
    here = root / platform / game_id / variant
    try:
        said = json.loads((here / "runtime.json").read_text())
    except (OSError, ValueError):
        return None
    if not isinstance(said, dict) or said.get("version") != 1 or not isinstance(said.get("files"), list):
        return None
    files = []
    for entry in said["files"]:
        name = entry.get("name") if isinstance(entry, dict) else None
        size = entry.get("size") if isinstance(entry, dict) else None
        if not isinstance(name, str) or not FILE_RE.match(name) or not isinstance(size, int) or size < 0:
            return None
        sha = entry.get("sha256")
        files.append(
            RuntimeFile(name, size, here / "files" / name, sha if isinstance(sha, str) and SHA_RE.match(sha) else None)
        )
    if not files:
        return None
    return Runtime(str(said.get("name") or variant), str(said.get("script") or ""), tuple(files))


def of_game(root: Path | None, platform: str, game_id: str, variants: list[str]) -> dict:
    """{variant: describe()} for each of a game's variants that has a runtime."""
    out = {}
    for variant in variants:
        runtime = find(root, platform, game_id, variant) if variant else None
        if runtime is not None:
            out[variant] = runtime.describe()
    return out


def root_from_env(env: dict | os._Environ = os.environ) -> Path | None:
    where = env.get("GOTG_RUNTIMES_DIR", "")
    return Path(where) if where else None
