"""The "Stream to..." row: the hosts this account can reach, as values.

The client owns the list (`gotg stream hosts --json`, the registry's v1 wire
format in docs/streaming-plan.md); this module reads it and keeps the row's
cursor, with no pygame, so it is tested. A version this picker does not
speak, a missing client or garbage is "no row", never a crash.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, replace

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

    @property
    def target(self) -> str:
        """Where Moonlight points."""
        return f"{self.address}:{self.port}"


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


def label(host: Host) -> str:
    """One host's words in the list: whose it is and how many it seats. The
    GPU is left out; at up to 64 characters it would not fit the list."""
    whose = "shared" if host.shared else "yours"
    seats = f"{host.capacity} session" + ("" if host.capacity == 1 else "s")
    return " · ".join((host.name, whose, host.backend, seats))


@dataclass(frozen=True)
class StreamRow:
    """The row's state: the hosts last heard and which one the cursor is on."""

    hosts: tuple[Host, ...] = ()
    cursor: int = 0

    def heard(self, hosts: tuple[Host, ...] | None) -> StreamRow:
        """A new answer. The cursor stays on the host it was on (by owner and
        name), since an expiry shifts every host after it; None (no answer) keeps what was heard before."""
        if hosts is None:
            return self
        here = self.selected
        index = next(
            (i for i, h in enumerate(hosts) if here and (h.owner, h.name) == (here.owner, here.name)),
            min(self.cursor, max(len(hosts) - 1, 0)),
        )
        return replace(self, hosts=hosts, cursor=index)

    def live(self, now: float) -> StreamRow:
        """Without the hosts the registry would already have dropped: the row
        is asked rarely, and a host past three missed beats is not there."""
        return self.heard(tuple(h for h in self.hosts if h.expires_at > now))

    def move(self, step: int) -> StreamRow:
        if not self.hosts:
            return self
        return replace(self, cursor=max(0, min(len(self.hosts) - 1, self.cursor + step)))

    @property
    def visible(self) -> bool:
        return bool(self.hosts)

    @property
    def selected(self) -> Host | None:
        return self.hosts[self.cursor] if self.hosts else None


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


def choice(machine: Machine, platform: str, behind: frozenset[str] = frozenset()) -> Choice:
    """What the chooser says about one machine for a game on `platform`, in
    the order `gotg stream play` refuses (stream_host_refusal). `behind` names
    the machines whose GOTG is older but still streams the game."""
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
    if not machine.installed and machine.builds_on_play:
        return Choice(machine, "installs first", True)
    if not machine.installed:
        return Choice(machine, "not installed", False)
    if machine.name in behind:
        return Choice(machine, "older GOTG", True)
    return Choice(machine, "ready", True)


@dataclass(frozen=True)
class Chooser:
    """The machines for one game; None while the answer is still coming."""

    game: str
    choices: tuple[Choice, ...] | None = None

    def heard(self, machines: tuple[Machine, ...] | None, behind: frozenset[str] = frozenset()) -> Chooser:
        """No answer at all reads as no machines, so the list never asks forever."""
        platform = self.game.partition("/")[0]
        return replace(self, choices=tuple(choice(m, platform, behind) for m in machines or ()))

    @property
    def asking(self) -> bool:
        return self.choices is None

    @property
    def first_able(self) -> int:
        """Where the cursor starts: the first machine that can be chosen, else the first."""
        return next((i for i, c in enumerate(self.choices or ()) if c.able), 0)


def ask_game(game: str) -> tuple[Machine, ...] | None:
    """`gotg stream hosts --game <platform>/<id>`; None as for ask()."""
    out = client.ask(["stream", "hosts", "--game", game], timeout=ASK_TIMEOUT_GAME)
    return None if out is None else parse_game(out)


def others(hosts: tuple[Host, ...]) -> bool:
    """Whether there is a machine to stream from besides this one: the Stream row."""
    return any(not h.is_self for h in hosts)
