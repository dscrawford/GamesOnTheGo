"""The hosts this account can stream from, as values, with no pygame so it is tested.

`gotg stream hosts` answers v1 (whether a game menu offers Stream at all) and
v2 with `--game` (that menu's chooser). A version this picker does not speak,
a missing client or garbage is "no hosts", never a crash.
"""

from __future__ import annotations

import json
from collections.abc import Mapping
from dataclasses import dataclass, replace
from types import MappingProxyType

from . import client

ASK_TIMEOUT = 3
# The chooser waits on screen with "Asking…", so it can wait longer than a poll.
ASK_TIMEOUT_GAME = 10
VERSION = 1
BACKENDS = ("wolf", "sunshine")


@dataclass(frozen=True)
class Host:
    name: str
    backend: str
    address: str
    port: int
    gpu: str
    capacity: int
    owner: str
    shared: bool
    expires_at: int
    is_self: bool = False


def _host(item: object) -> Host | None:
    if not isinstance(item, dict):
        return None
    text = {k: item.get(k) for k in ("name", "backend", "address", "gpu", "owner")}
    numbers = {k: item.get(k) for k in ("port", "capacity", "expires_at")}
    if not all(isinstance(v, str) for v in text.values()) or not text["name"] or not text["address"]:
        return None
    # bool is an int to isinstance; a `true` port is garbage, not port 1.
    if not all(type(v) is int for v in numbers.values()):
        return None
    if text["backend"] not in BACKENDS or not isinstance(item.get("shared"), bool):
        return None
    return Host(**text, **numbers, shared=item["shared"], is_self=item.get("self") is True)


def parse(text: str | None) -> tuple[Host, ...] | None:
    """The client's JSON as hosts in the order the registry gave them (yours,
    then shared); None for nothing, garbage or a version not spoken here. A
    malformed entry is dropped alone."""
    try:
        data = json.loads(text or "")
    except (TypeError, ValueError):
        return None
    if not isinstance(data, dict) or type(data.get("version")) is not int or data["version"] != VERSION:
        return None
    items = data.get("hosts")
    if not isinstance(items, list):
        return None
    return tuple(h for h in map(_host, items) if h is not None)


def ask() -> tuple[Host, ...] | None:
    """`gotg stream hosts --json`; None when the client is missing, hung,
    failed (no service, unreachable) or too old to know `stream`."""
    out = client.ask(["stream", "hosts", "--json"], timeout=ASK_TIMEOUT)
    return None if out is None else parse(out)


def who(players: list[dict]) -> str:
    """Who is connected to this session: its seated players, in order, as the
    panel's one line (danstick's `players`, already sorted by `Danstick`)."""
    return " · ".join(
        f"P{p['player']} {p['name']}" if isinstance(p.get("name"), str) and p["name"] else f"P{p['player']}"
        for p in players
        if isinstance(p, dict) and type(p.get("player")) is int
    )


# "Stream" on a game: the owner's machines that could run it, each with its
# state, from registry v2 (`gotg stream hosts --game <platform>/<id>`).
GAME_VERSION = 2
# The per-game protocol this picker's client speaks (stream-client.sh).
PROTOCOL = 1
NONE_INSTALLING: Mapping[str, str] = MappingProxyType({})


@dataclass(frozen=True)
class Machine:
    name: str
    owner: str
    shared: bool
    protocol: int
    busy: str
    installed: bool
    runnable: bool
    builds_on_play: bool = False
    is_self: bool = False


@dataclass(frozen=True)
class Choice:
    """One machine in the chooser: its words, and whether it can be chosen."""

    machine: Machine
    state: str
    able: bool
    # Choosing it asks the host to install the game rather than stream it.
    install: bool = False

    @property
    def label(self) -> str:
        return f"{self.machine.name} · {self.state}"


def _machine(item: object) -> Machine | None:
    if not isinstance(item, dict):
        return None
    name, owner, busy, game = item.get("name"), item.get("owner"), item.get("busy", ""), item.get("game")
    if not (isinstance(name, str) and name and isinstance(owner, str) and isinstance(busy, str)):
        return None
    if type(item.get("protocol", 0)) is not int or not isinstance(item.get("shared"), bool):
        return None
    if not isinstance(game, dict) or not all(isinstance(game.get(k), bool) for k in ("installed", "runnable")):
        return None
    return Machine(
        name,
        owner,
        item["shared"],
        item.get("protocol", 0),
        busy,
        game["installed"],
        game["runnable"],
        item.get("builds_on_play") is True,
        item.get("self") is True,
    )


def parse_game(text: str | None) -> tuple[Machine, ...] | None:
    """The v2 answer for one game; None for nothing, garbage or another version.
    A malformed host is dropped alone, and this machine is never offered."""
    try:
        data = json.loads(text or "")
    except (TypeError, ValueError):
        return None
    if not isinstance(data, dict) or type(data.get("version")) is not int or data["version"] != GAME_VERSION:
        return None
    items = data.get("hosts")
    if not isinstance(items, list):
        return None
    return tuple(m for m in map(_machine, items) if m is not None and not m.is_self)


def choice(
    machine: Machine,
    platform: str,
    behind: frozenset[str] = frozenset(),
    installing: Mapping[str, str] = NONE_INSTALLING,
) -> Choice:
    """What the chooser says about one machine for a game on `platform`, in
    the order `gotg stream play` refuses (stream_host_refusal). `behind` names
    the machines whose GOTG is older but still streams the game; `installing`
    maps a machine installing it for this picker to how far it has got."""
    if machine.protocol < PROTOCOL:
        return Choice(machine, "older GOTG", False)
    if machine.protocol > PROTOCOL:
        return Choice(machine, "newer GOTG: update here", False)
    if machine.busy == "locked":
        return Choice(machine, "locked", False)
    if machine.busy:
        return Choice(machine, f"busy: {machine.busy}", False)
    if not machine.runnable:
        return Choice(machine, f"does not run {platform}", False)
    if not machine.installed and machine.name in installing:
        return Choice(machine, " · ".join(filter(None, ("installing", installing[machine.name]))), False)
    if not machine.installed and machine.builds_on_play:
        return Choice(machine, "installs first", True)
    if not machine.installed:
        return Choice(machine, "installs first", True, install=True)
    if machine.name in behind:
        return Choice(machine, "older GOTG", True)
    return Choice(machine, "ready", True)


@dataclass(frozen=True)
class Chooser:
    """The machines for one build of a game (`variant`, "" the plain one); None while the answer is still coming."""

    game: str
    variant: str = ""
    choices: tuple[Choice, ...] | None = None
    machines: tuple[Machine, ...] = ()
    behind: frozenset[str] = frozenset()

    def heard(
        self,
        machines: tuple[Machine, ...] | None,
        behind: frozenset[str] = frozenset(),
        installing: Mapping[str, str] = NONE_INSTALLING,
    ) -> Chooser:
        """No answer at all reads as no machines, so the list never asks forever."""
        platform = self.game.partition("/")[0]
        return replace(
            self,
            choices=tuple(choice(m, platform, behind, installing) for m in machines or ()),
            machines=machines or (),
            behind=behind,
        )

    def installing(self, progress: Mapping[str, str]) -> Chooser:
        """The same answer, with the machines installing this game for us said so."""
        return self if self.asking else self.heard(self.machines, self.behind, progress)

    @property
    def asking(self) -> bool:
        return self.choices is None

    @property
    def first_able(self) -> int:
        """Where the cursor starts: the first machine that can be chosen, else the first."""
        return next((i for i, c in enumerate(self.choices or ()) if c.able), 0)


def ask_game(game: str, variant: str = "") -> tuple[Machine, ...] | None:
    """`gotg stream hosts --game <platform>/<id> [--variant v]`: installed is that build's; None as for ask()."""
    out = client.ask(
        ["stream", "hosts", "--game", game, *(["--variant", variant] if variant else [])], timeout=ASK_TIMEOUT_GAME
    )
    return None if out is None else parse_game(out)


def others(hosts: tuple[Host, ...]) -> bool:
    """Whether there is a machine to stream from besides this one: the Stream row."""
    return any(not h.is_self for h in hosts)
