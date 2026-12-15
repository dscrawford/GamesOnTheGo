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
    return Host(**text, **numbers, shared=item["shared"])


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
