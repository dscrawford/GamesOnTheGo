"""The other ways one game can be run.

A variant is a second environment for the same game — a mod, a port, a frame
rate, a four-player split screen — and the client reaches it as
`gotg play <id> <variant>`. They are files rather than catalog rows
(`env/games/<platform>/<id>.<variant>.nix`), because what a mod *is* is a
build, and the catalog knows only about bytes on a server.

So this reads the directory, which is what the client does. Not
`gotg complete variants`: that filters the whole catalog through jq to find the
platform this program already knows, and the grid asks the moment a menu opens.

The one thing the directory cannot answer is whether a mod can run: a mod
states the game versions it was built against, and with nothing here inside
that window there is no launch it could do. The client is asked for those by
name — a short list, usually empty — and they are left out, because a row that
answers with a paragraph is a row somebody presses twice. That asking takes
most of a second, so the menu opens on `listed` and drops what
`disabled_for` names when it lands.
"""

from __future__ import annotations

import json
import os
import re
from dataclasses import dataclass
from pathlib import Path

from . import gpu
from .catalog import Game
from .client import ask

# What the client will accept after an id — env.sh's own rule. A file with a
# stray second dot makes a name `gotg play` rejects, and offering it here would
# be a menu row that cannot work.
NAME = re.compile(r"^[a-z0-9][a-z0-9_-]*$")


def env_dir() -> Path | None:
    """The client's environment files, which the wrapper points at. None where
    this is running from a checkout with no client beside it — then a game
    simply has no variants, and the menu is what it always was."""
    for key in ("GOTG_UI_ENV", "GOTG_ENV_DIR"):
        found = os.environ.get(key)
        if found:
            return Path(found)
    root = os.environ.get("GOTG_ROOT")
    return Path(root) / "env" if root else None


# The client walks one game's install directory and reads built manifests; a
# hung client must not hold a menu closed.
DISABLED_TIMEOUT = 3


def disabled_for(game: Game) -> frozenset[str]:
    """Which of this game's variants no version installed here can run.

    Silent on failure, and empty for a client too old to know the subcommand:
    the menu then offers what it always offered, and the launch still refuses
    in words. Hiding a working mod because a subprocess failed would be the
    worse half of the trade.
    """
    out = ask(["complete", "disabled", f"{game.platform}/{game.id}"], timeout=DISABLED_TIMEOUT)
    if out is None:
        return frozenset()
    return frozenset(line.strip() for line in out.splitlines() if line.strip())


def listed(game: Game, where: Path | None = None, card: str | None = None) -> tuple[tuple[str, ...], bool]:
    """Every variant the files name, sorted, and whether the client must still be asked which cannot run.

    Sorted rather than in directory order: the list is a menu somebody learns
    the shape of, and a filesystem's order is not stable between machines.
    """
    where = where if where is not None else env_dir()
    if where is None:
        return (), False
    try:
        files = list((where / "games" / game.platform).glob(f"{game.id}.*.nix"))
    except OSError:
        return (), False
    names = {file.name[len(game.id) + 1 : -len(".nix")] for file in files}
    names = {name for name in names if NAME.match(name)}
    names -= hidden(game, where, card)
    return tuple(sorted(names | emulate_for(game, where))), bool(names)


def hidden(game: Game, where: Path, card: str | None = None) -> frozenset[str]:
    """Builds played only by name (env.sh env_variant_hidden): `<id>.json`'s hidden_variants, kept for the
    save set they own, and its variants_for_gpus whose cards this machine's is not."""
    try:
        said = json.loads((where / "games" / game.platform / f"{game.id}.json").read_text())
    except (OSError, ValueError):
        return frozenset()
    if not isinstance(said, dict):
        return frozenset()
    names = said.get("hidden_variants")
    out = {n for n in names if isinstance(n, str)} if isinstance(names, list) else set()
    for_gpus = said.get("variants_for_gpus")
    if isinstance(for_gpus, dict) and for_gpus:
        here = card if card is not None else gpu.vendor()
        out |= {n for n, cards in for_gpus.items() if isinstance(cards, list) and here not in cards}
    return frozenset(out)


def variants_for(game: Game, where: Path | None = None) -> tuple[str, ...]:
    """Every variant of one game that can run, sorted, or nothing at all."""
    names, check = listed(game, where)
    if not check:
        return names
    disabled = disabled_for(game)
    return tuple(name for name in names if name not in disabled)


def plain_and_default(
    game: Game, variants: tuple[str, ...], where: Path | None = None, card: str | None = None
) -> tuple[bool, str | None]:
    """`<id>.json` beside the variant files: whether the plain game runs, and the mod the menu starts on.

    The service's /ports reads the same file (gotg.ports.plain_runs_and_default),
    so the website's Mods: choice starts where this one does. A game whose plain
    build does not run starts on its default for this machine's card
    (default_variant_by_gpu, as env_default_variant), else its declared default,
    else its first mod."""
    where = where if where is not None else env_dir()
    said = {}
    if where is not None:
        try:
            said = json.loads((where / "games" / game.platform / f"{game.id}.json").read_text())
        except (OSError, ValueError):
            said = {}
    said = said if isinstance(said, dict) else {}
    plain = said.get("plain_runs") is not False or not variants
    by_gpu = said.get("default_variant_by_gpu")
    if isinstance(by_gpu, dict) and not plain:
        default = by_gpu.get(card if card is not None else gpu.vendor())
        if isinstance(default, str) and default in variants:
            return plain, default
    default = said.get("default_variant")
    if isinstance(default, str) and default in variants:
        return plain, default
    return plain, None if plain else variants[0]


def state_dir() -> Path:
    """The client's state directory, by the same rule it uses."""
    state = os.environ.get("GOTG_STATE_DIR")
    if not state:
        base = os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state")
        state = os.path.join(base, "gotg")
    return Path(state)


def built_env(attr: str) -> Path | None:
    """Where the environment `attr` is built, as the client's env_root finds it.

    A game built from a library is a root under games/ whose spec names its
    environment's store path; nothing is under roots/ for it any more. The
    old roots directory is still read for a machine that has not updated.
    """
    for spec in sorted((state_dir() / "games").glob("*/share/gotg/spec.json")):
        try:
            data = json.loads(spec.read_text())
        except (OSError, ValueError):
            continue
        env = data.get("env") if isinstance(data, dict) and data.get("attr") == attr else None
        if isinstance(env, str) and env:
            return Path(env)
    legacy = Path(os.environ.get("GOTG_ROOTS_DIR") or state_dir() / "roots") / attr
    return legacy if legacy.exists() else None


def emulate_for(game: Game, where: Path) -> set[str]:
    """`emulate` where it would do something, and nothing where it would not.

    Some games run on something other than their platform's emulator -- a
    native port off a decompilation. This is the way back, and it is worth
    offering: a port is younger than the emulator it replaces, so when one of
    the two has the bug, this is how a person finds out which.

    Not offered for every game with an environment of its own, which is a
    different and much larger set: most of those are the platform's emulator
    with settings added, and swapping one for the bare platform would only
    drop the settings. The environment says which it is, with a marker its
    build carries, so this reads the built environment -- the client's own rule, in
    env_variant_names, found the way env_root finds it.

    The name is reserved rather than a file (see env_attr), so there is
    nothing for the glob above to find. A real <id>.emulate.nix wins there,
    exactly as it does in the client.
    """
    if game.handler == "composite":
        return set()  # no file of its own for the emulator to run
    platform = where / f"{game.platform}.nix"
    env = built_env(f"env-{game.platform}-{game.id.replace('.', '_')}")
    try:
        if env is not None and (env / "share" / "gotg" / "native-port").exists() and platform.is_file():
            return {"emulate"}
    except OSError:
        return set()
    return set()


# A split screen: `2p`, or `<build>-2p` for a split of another of the game's builds.
SPLIT = re.compile(r"^(?:(?P<of>[a-z0-9][a-z0-9_-]*)-)?(?P<screens>[2-9])p$")
# A frame rate: `60fps`.
FPS = re.compile(r"^(?P<fps>[0-9]+)fps$")
# What makes an environment a native port rather than an emulator: the marker
# machinery/lib.nix turns into share/gotg/native-port, or a helper that sets it.
NATIVE_FILE = re.compile(r"^\s*nativePort\s*=\s*true\b|\bhelpers\.(?:harkinianPort|recompPort)\b", re.M)
NATIVE = "native"
EMULATE = "emulate"
SPLITSCREEN = "splitscreen"
FRAME_RATE = "frame rate"


@dataclass(frozen=True)
class Shown:
    """One build in a list of mods: its row alone, and the drop-down it joins when it has company."""

    label: str
    group: str | None = None
    member: str | None = None


def split_of(name: str | None) -> tuple[str | None, int] | None:
    """The build a split-screen variant splits (None for the plain one) and its screens, or None for any other."""
    found = SPLIT.match(name or "")
    return (found["of"], int(found["screens"])) if found else None


def _native_file(path: Path) -> bool:
    try:
        return bool(NATIVE_FILE.search(path.read_text(errors="replace")))
    except OSError:
        return False


def said_of(game: Game, where: Path | None = None) -> dict:
    """`<id>.json` beside the variant files, or {}."""
    where = where if where is not None else env_dir()
    if where is None:
        return {}
    try:
        said = json.loads((where / "games" / game.platform / f"{game.id}.json").read_text())
    except (OSError, ValueError):
        return {}
    return said if isinstance(said, dict) else {}


def name_of(said: dict, variant: str) -> str:
    """The name a variant goes by (`<id>.json` "names"); a split of a renamed build follows it."""
    names = said.get("names") if isinstance(said.get("names"), dict) else {}
    if isinstance(names.get(variant), str):
        return names[variant]
    split = split_of(variant)
    if split is not None and split[0]:
        return f"{name_of(said, split[0])}-{split[1]}p"
    return variant


def describe(game: Game, variants: tuple[str, ...], where: Path | None = None) -> dict[str | None, Shown]:
    """How each build is shown in a list of mods: the plain one as `native` or `emulate`, the rest by name,
    split screens, frame rates and the groups `<id>.json` names each as one drop-down.

    Only what is shown: the variants keep the names saves, installs and launchers are keyed by."""
    where = where if where is not None else env_dir()
    games = where / "games" / game.platform if where is not None else None
    if games is None:
        return arrange(variants)
    native = frozenset(n for n in variants if _native_file(games / f"{game.id}.{n}.nix"))
    return arrange(variants, said_of(game, where), _native_file(games / f"{game.id}.nix"), native)


def arrange(
    variants: tuple[str, ...],
    said: dict | None = None,
    plain_native: bool = False,
    native: frozenset[str] = frozenset(),
) -> dict[str | None, Shown]:
    """describe, given what the files say: `<id>.json`, whether the plain build is a port, and which variants are."""
    said = said or {}
    declared = said.get("groups") if isinstance(said.get("groups"), dict) else {}
    member_of = {
        v: (str(header), str(text))
        for header, members in declared.items()
        if isinstance(members, dict)
        for v, text in members.items()
    }
    labels: dict[str | None, str] = {None: NATIVE if plain_native else EMULATE}
    names = said.get("names") if isinstance(said.get("names"), dict) else {}
    for name in variants:
        shown = name_of(said, name)
        # GTA VI's PengVIn is native too, yet it is one runtime beside Darner, not "the port".
        unnamed_port = name in native and name not in names
        if name == EMULATE:
            labels[name] = EMULATE
        elif (shown == NATIVE or unnamed_port) and NATIVE not in labels.values() and split_of(name) is None:
            labels[name] = NATIVE
        else:
            labels[name] = shown
    out: dict[str | None, Shown] = {None: Shown(labels[None])}
    for name in variants:
        split, fps = split_of(name), FPS.match(name)
        if name in member_of:
            header, text = member_of[name]
            out[name] = Shown(f"{header} · {text}", header, text)
        elif split is not None:
            of = SPLITSCREEN if split[0] is None else f"{labels.get(split[0], name_of(said, split[0]))} {SPLITSCREEN}"
            out[name] = Shown(f"{of} · {split[1]} screens", of, f"{split[1]} screens")
        elif fps:
            out[name] = Shown(f"{fps['fps']} fps", FRAME_RATE, f"{fps['fps']} fps")
        else:
            out[name] = Shown(labels[name])
    return out


def labels_for(game: Game, variants: tuple[str, ...], where: Path | None = None) -> dict[str | None, str]:
    """Each build's row alone (describe's label)."""
    return {name: shown.label for name, shown in describe(game, variants, where).items()}


def rooted(game: Game, variants: tuple[str, ...], where: Path | None = None) -> frozenset[str | None]:
    """Which builds are here: a root under games/ (None the plain game), as the client's library_attr names them."""
    games = where if where is not None else state_dir() / "games"
    attr = f"{game.platform}.{game.id}"
    try:
        return frozenset(
            name for name in (None, *variants) if os.path.lexists(games / (attr if name is None else f"{attr}.{name}"))
        )
    except OSError:
        return frozenset()
