"""What the details band under the grid says about the selected game.

Two catalog rows can share a title ("Banjo-kazooie" USA 1.0, which the native
port takes, and Rev 1, which only ares runs), so the band names what tells them
apart: platform, region, revision, id, which build runs it, installed, size.
Only what the catalog cache and the env files know: no network or client call
per hover. No pygame here.
"""

from __future__ import annotations

import re
from dataclasses import dataclass
from pathlib import Path

from . import variants
from .catalog import Game
from .recent import Recent

PLATFORMS = {
    "3ds": "Nintendo 3DS",
    "gamecube": "GameCube",
    "gb": "Game Boy",
    "gba": "Game Boy Advance",
    "gbc": "Game Boy Color",
    "genesis": "Mega Drive / Genesis",
    "n64": "Nintendo 64",
    "nds": "Nintendo DS",
    "nes": "NES",
    "ps2": "PlayStation 2",
    "ps4": "PlayStation 4",
    "psx": "PlayStation",
    "snes": "SNES",
    "switch": "Nintendo Switch",
    "wii": "Wii",
    "wiiu": "Wii U",
    "xboxseries": "Xbox Series",
}

# What each platform's env file (`env/<platform>.nix`) runs; tests hold these to its header.
EMULATORS = {
    "3ds": "Azahar",
    "gamecube": "Dolphin",
    "gb": "RetroArch (Gambatte)",
    "gba": "RetroArch (mGBA)",
    "gbc": "RetroArch (Gambatte)",
    "genesis": "RetroArch (Genesis Plus GX)",
    "n64": "RetroArch (mupen64plus-next)",
    "nds": "melonDS",
    "nes": "RetroArch (Nestopia)",
    "ps2": "PCSX2",
    "ps4": "shadPS4",
    "psx": "RetroArch (SwanStation)",
    "snes": "RetroArch (Snes9x)",
    "switch": "Ryubing",
    "wii": "Dolphin",
    "wiiu": "Cemu",
    "xboxseries": "larp (Proton)",
}

REGIONS = {"usa": "USA", "eur": "Europe", "jpn": "Japan", "world": "World"}

# No-Intro/Redump tags in a catalog file name, then the importer's id suffixes.
# `_rev` wants a digit or one letter after it: `_revenge` and `_revolution` are titles.
FILE_VERSION = re.compile(r"\((Rev [0-9A-Z]+|v\d+(?:\.\d+)*[a-z]?)\)")
ID_REV = re.compile(r"_rev(\d+|[a-z])$")
ID_VERSION = re.compile(r"_v(\d+(?:_\d+)*)$")
ORIGINAL = "original release"

# Every `helpers.*Port` sets nativePort; variants.NATIVE_FILE knows only some.
PORT_HELPER = re.compile(r"\bhelpers\.\w+Port\b")
# A native env file's header: "<title> on <port>, ..." or "<title> — <port>, ...".
PORT_NAME = re.compile(r"^#\s*.*?(?: on | — )(?P<name>.+?)(?:,|\. |\.$| \(| in place of|$)")


def platform_name(platform: str) -> str:
    return PLATFORMS.get(platform, platform)


def region_name(region: str) -> str:
    return REGIONS.get(region, region.upper())


def version_of(game: Game) -> str:
    """The revision or version: the file's own tag, else the id's suffix, else the original release."""
    for name in game.files:
        found = FILE_VERSION.search(name)
        if found:
            return found[1]
    if found := ID_REV.search(game.id):
        return f"Rev {found[1].upper()}"
    if found := ID_VERSION.search(game.id):
        return "v" + found[1].replace("_", ".")
    return ORIGINAL


def size_text(size: int | None) -> str | None:
    if size is None:
        return None
    for unit, scale in (("GiB", 1 << 30), ("MiB", 1 << 20), ("KiB", 1 << 10)):
        if size >= scale:
            return f"{size / scale:.1f} {unit}"
    return f"{size} B"


def _read(path: Path) -> str | None:
    try:
        return path.read_text(errors="replace")
    except OSError:
        return None


def is_port(text: str | None) -> bool:
    return bool(text) and bool(variants.NATIVE_FILE.search(text) or PORT_HELPER.search(text))


def port_name(text: str | None) -> str | None:
    """The port a native env file names in its first line, or None when it names none plainly."""
    first = (text or "").splitlines()[0] if text else ""
    found = PORT_NAME.match(first)
    if not found:
        return None
    name = found["name"].strip()
    return None if not name or name.startswith("the ") or "`" in name else name


@dataclass(frozen=True)
class Build:
    """Which build a plain `gotg play` runs, and the other builds the game offers."""

    native: bool
    runner: str | None
    own: bool = False
    others: tuple[str, ...] = ()


def build_of(game: Game, where: Path | None = None) -> Build | None:
    """From the env files, as the Mods menu reads them; None with no env files beside the picker."""
    where = where if where is not None else variants.env_dir()
    if where is None:
        return None
    games = where / "games" / game.platform
    plain = _read(games / f"{game.id}.nix")
    names, _check = variants.listed(game, where)
    shown = variants.describe(game, names, where)
    # One entry per drop-down or row, marked native when any build under it is a port.
    others: dict[str, bool] = {}
    for name in names:
        label = shown[name].group or shown[name].label
        port = name != variants.EMULATE and label != variants.NATIVE and is_port(_read(games / f"{game.id}.{name}.nix"))
        others[label] = others.get(label, False) or port
    listed = tuple(f"{label} (native)" if port else label for label, port in others.items())
    if is_port(plain):
        return Build(True, port_name(plain), True, listed)
    return Build(False, EMULATORS.get(game.platform), plain is not None, listed)


def build_text(build: Build | None) -> str | None:
    """"native port, Banjo: Recompiled" or "emulator, RetroArch (mupen64plus-next)", and the other builds."""
    if build is None:
        return None
    kind = "native port" if build.native else "emulator"
    text = f"{kind}, {build.runner}" if build.runner else kind
    if build.own and not build.native:
        text += " with settings of its own"
    if build.others:
        text += "  ·  also: " + ", ".join(build.others)
    return text


def lines_for(game: Game, installed: bool, outdated: bool = False, where: Path | None = None) -> tuple[str, str]:
    """The band's two lines: what the game is, then how it runs and what it costs."""
    first = "  ·  ".join(
        (platform_name(game.platform), region_name(game.region), version_of(game), f"{game.platform}/{game.id}")
    )
    state = ("installed, update available" if outdated else "installed") if installed else "not installed"
    size = size_text(game.size_bytes)
    second = [build_text(build_of(game, where)), state, f"{size} download" if size else None]
    return first, "  ·  ".join(part for part in second if part)


# The env files are read once per game and state, not once per frame.
_lines = Recent(64)


def lines(game: Game | None, installed: bool, outdated: bool = False) -> tuple[str, ...]:
    if game is None:
        return ()
    key = (game.key, installed, outdated)
    found = _lines.get(key)
    return found if found is not None else _lines.put(key, lines_for(game, installed, outdated))
