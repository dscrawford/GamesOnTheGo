"""Your other machines after an update: "Update <machine> too?", one at a time.

The client owns the list (`gotg machines --json`, docs/machine-updates.md)
and each machine's words; this module decides which ones to offer and walks
the questions, with no pygame, so it is tested. A version this picker does
not speak, a missing client or garbage is "nothing to offer", never a crash.
"""

from __future__ import annotations

import json
from dataclasses import dataclass, replace

from . import client

ASK_TIMEOUT = 10
VERSION = 1
# Set across the restart into the new picker, which then offers the others.
OFFER_ENV = "GOTG_UI_OFFER_MACHINES"


@dataclass(frozen=True)
class Machine:
    name: str
    rev: str
    status: str
    is_self: bool
    managed: bool
    wanted: bool

    @property
    def short(self) -> str:
        return self.rev[:7] if self.rev else "-"


@dataclass(frozen=True)
class Machines:
    here: str
    machines: tuple[Machine, ...]
    # The config's `update_others`: ask (the default), always, or never.
    update_others: str = "ask"

    @property
    def behind(self) -> tuple[Machine, ...]:
        """The ones an update here could be offered to: the user's own, not
        this one, not the cluster's, with a pin, on another revision, not
        already asked."""
        return tuple(
            m
            for m in self.machines
            if not m.is_self and not m.managed and not m.wanted and m.rev and m.rev != self.here
        )


def _machine(item: object) -> Machine | None:
    if not isinstance(item, dict):
        return None
    name, rev, status = item.get("name"), item.get("rev"), item.get("status")
    flags = {k: item.get(k) for k in ("self", "managed", "wanted")}
    if not (isinstance(name, str) and name and isinstance(rev, str) and isinstance(status, str)):
        return None
    if not all(isinstance(v, bool) for v in flags.values()):
        return None
    return Machine(name, rev, status, flags["self"], flags["managed"], flags["wanted"])


def parse(text: str | None) -> Machines | None:
    """The client's JSON; None for nothing, garbage or another version. A
    malformed machine is dropped alone."""
    try:
        data = json.loads(text or "")
    except (TypeError, ValueError):
        return None
    if not isinstance(data, dict) or type(data.get("version")) is not int or data["version"] != VERSION:
        return None
    items, here = data.get("machines"), data.get("here")
    if not isinstance(items, list) or not isinstance(here, str):
        return None
    setting = data.get("update_others")
    setting = setting if setting in ("ask", "always", "never") else "ask"
    return Machines(here, tuple(m for m in map(_machine, items) if m is not None), setting)


@dataclass(frozen=True)
class Offer:
    """The screen after an update: every machine and its words, and the
    questions still to ask, front first."""

    machines: Machines
    queue: tuple[str, ...]
    asked: tuple[str, ...] = ()

    @classmethod
    def after_update(cls, machines: Machines | None) -> Offer | None:
        """None when there is nothing to ask: no answer, nobody behind, or
        `update_others: never`. `always` was the client's to do already."""
        if machines is None or machines.update_others != "ask" or not machines.behind:
            return None
        return cls(machines, tuple(m.name for m in machines.behind))

    @property
    def question(self) -> str | None:
        return f"Update {self.queue[0]} too?" if self.queue else None

    @property
    def done(self) -> bool:
        return not self.queue

    def yes(self) -> tuple[Offer, tuple[str, ...]]:
        """This one asked; the names to ask the client for."""
        if not self.queue:
            return self, ()
        name = self.queue[0]
        return replace(self, queue=self.queue[1:], asked=(*self.asked, name)), (name,)

    def no(self) -> Offer:
        return replace(self, queue=self.queue[1:])

    def all(self) -> tuple[Offer, tuple[str, ...]]:
        """Every one left, without another question."""
        return replace(self, queue=(), asked=(*self.asked, *self.queue)), self.queue

    def heard(self, machines: Machines | None) -> Offer:
        """A fresher list for the words; the questions stay as they were."""
        return self if machines is None else replace(self, machines=machines)

    def rows(self) -> list[tuple[str, str, str, bool]]:
        """(name, short rev, words, is the one asked about) for every machine but this one."""
        current = self.queue[0] if self.queue else None
        return [
            (m.name, m.short, m.status, m.name == current)
            for m in self.machines.machines
            if not m.is_self
        ]


def ask() -> Machines | None:
    """`gotg machines --json`; None when the client is missing, failed (no
    service, unreachable) or too old to know `machines`."""
    out = client.ask(["machines", "--json"], timeout=ASK_TIMEOUT)
    return None if out is None else parse(out)


def request(names: tuple[str, ...]) -> None:
    """`gotg machines ask` for each; a refusal shows in the next list's words."""
    for name in names:
        client.ask(["machines", "ask", name], timeout=ASK_TIMEOUT)
