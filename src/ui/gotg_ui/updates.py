"""What is out of date, asked of the client, as the grid draws it.

The client owns the answer (`gotg complete updates`, src/client/lib/updates.sh):
whether the library is behind where it came from, whether the roots Steam
starts are what the library would build, and which installed games have a
root that is not what the lock would build or a release the install lacks.
This module only reads that answer and turns it into a badge and a chip --
the decisions a frame needs, with no pygame in them, so they are tested.

An older client prints nothing for a subcommand it does not know, and a
version it does not speak is the same as nothing: no chip, no badges.
"""

from __future__ import annotations

import json
import os
import shutil
import signal
import subprocess
from collections.abc import Iterable, Mapping
from dataclasses import dataclass

from . import client
from .launch import gotg_bin

# The answer is a cache and a walk of the disk; a hung client must not hold
# the window closed.
ASK_TIMEOUT = 3
VERSION = 1

# What a tile wears, in order of what matters most: an install on its way,
# an update waiting, here, or nothing.
RING = "ring"
ALERT = "alert"
INSTALLED = "installed"
NONE = ""


@dataclass(frozen=True)
class GameUpdate:
    key: tuple[str, str]
    attrs: tuple[str, ...]
    reasons: tuple[str, ...]


@dataclass(frozen=True)
class Report:
    available: bool
    behind: bool
    unbuilt: bool
    writable: bool
    stale: bool
    pending: bool
    picker: str | None
    # Whether the root Steam starts is what the lock wants: the one case a
    # picker running from elsewhere should restart into it.
    picker_current: bool
    games: Mapping[tuple[str, str], GameUpdate]


def parse(text: str) -> Report | None:
    """The client's JSON as a Report; None for nothing, garbage, or a version
    this picker does not speak -- all read as "nothing to say"."""
    try:
        data = json.loads(text or "")
    except (TypeError, ValueError):
        return None
    if not isinstance(data, dict) or type(data.get("version")) is not int or data["version"] != VERSION:
        return None
    gotg = data.get("gotg") if isinstance(data.get("gotg"), dict) else {}
    games: dict[tuple[str, str], GameUpdate] = {}
    for item in data.get("games") or []:
        if not isinstance(item, dict):
            continue
        key = item.get("key")
        if not isinstance(key, str):
            continue
        platform, sep, game_id = key.partition("/")
        if not (sep and platform and game_id):
            continue
        attrs = tuple(a for a in _strings(item.get("attrs")))
        reasons = tuple(r for r in _strings(item.get("reasons")))
        if reasons:
            games[(platform, game_id)] = GameUpdate((platform, game_id), attrs, reasons)
    picker = gotg.get("picker")
    return Report(
        available=bool(gotg.get("available")),
        behind=bool(gotg.get("behind")),
        unbuilt=bool(gotg.get("unbuilt")),
        writable=bool(data.get("writable")),
        stale=bool(data.get("stale")),
        pending=bool(data.get("pending")),
        picker=picker if isinstance(picker, str) and picker else None,
        picker_current=bool(gotg.get("picker_current")),
        games=games,
    )


def _strings(value: object) -> list[str]:
    """The strings in a list, and nothing from anything else: a bare string
    here would be iterated letter by letter."""
    return [v for v in value if isinstance(v, str)] if isinstance(value, list) else []


def outdated(report: Report | None, installed: Iterable[tuple[str, str]]) -> frozenset[tuple[str, str]]:
    """The installed games with an update waiting; a game the report names
    that is no longer installed is dropped."""
    if report is None:
        return frozenset()
    here = set(installed)
    return frozenset(key for key in report.games if key in here)


def badge(
    key: tuple[str, str],
    installed: Iterable[tuple[str, str]],
    waiting: Iterable[tuple[str, str]],
    rings: Iterable[tuple[str, str]],
) -> str:
    """What one tile wears: the ring of an install on its way wins, then the
    exclamation of an update waiting, then the arrow of a game that is here."""
    if key in set(rings):
        return RING
    if key in set(waiting):
        return ALERT
    if key in set(installed):
        return INSTALLED
    return NONE


# What the chip at the top right says, if anything.
UPDATE_AVAILABLE = "Update available"
RESTART_TO_UPDATE = "Restart to update"
UPDATING = "Updating…"
UPDATE_FAILED = "Update failed"
UPDATED_HERE = "Updated — this picker runs the checkout"
UP_TO_DATE = "Already up to date"
RESTART_FAILED = "Couldn't restart — open GOTG again"
AFTER_INSTALLS = "Update after installs finish"


PHASES = {
    "updating": UPDATING,
    "failed": UPDATE_FAILED,
    "updated-here": UPDATED_HERE,
    "up-to-date": UP_TO_DATE,
    "restart-failed": RESTART_FAILED,
    "busy": AFTER_INSTALLS,
}


def chip(report: Report | None, running_root: str | None, phase: str | None = None) -> str | None:
    """The words at the top right, or None for none.

    A library that cannot be written -- a store copy, from `nix run <lib>#ui`
    with nothing configured -- can be behind all it likes: no chip, since
    nothing here could move its pin. `phase` is the loop's word while an
    update runs or has just ended, and wins.
    """
    if phase is not None:
        return PHASES.get(phase)
    if report is None or not report.writable:
        return None
    if running_root and report.picker_current and report.picker and report.picker != running_root:
        return RESTART_TO_UPDATE
    if report.available:
        return UPDATE_AVAILABLE
    return None


def self_root() -> str | None:
    """The root this picker runs from, when it is a packaged one."""
    return os.environ.get("GOTG_UI_SELF") or None


class Check:
    """`gotg update --check`, running: the network and the evaluation behind
    the cached answer, in its own process group at a lower priority, so the
    loop can kill the lot on its way out -- an evaluation left running after
    the picker became the game would take the game's CPU on a Deck.

    Started only after `ask()` has answered: a client too old to know
    `--check` would read `update` with arguments as the full rebuild.
    """

    def __init__(self, argv: tuple[str, ...] = ("update", "--check")) -> None:
        self.process: subprocess.Popen | None
        # `nice` as a prefix rather than a preexec_fn: a preexec_fn forces the
        # fork-and-exec path, copying a pygame process's page tables, and is
        # unsafe with other threads alive, which the picker has. A Steam
        # launch has no Nix PATH, so a missing nice is simply not used.
        nice = shutil.which("nice")
        prefix = [nice, "-n", "10"] if nice else []
        try:
            self.process = subprocess.Popen(  # noqa: S603 — argv is ours, shell=False
                [*prefix, gotg_bin(), *argv],
                # Every opening asks GitHub for gotg's head (updates.sh).
                env={**os.environ, "GOTG_UPDATE_REV_TTL": "0"},
                stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
        except OSError:
            self.process = None

    @classmethod
    def start_after(cls, report: Report | None) -> Check | None:
        """The check, once the client has answered the quick question --
        and so is known to speak `--check`; None otherwise."""
        return cls() if report is not None else None

    def done(self) -> bool:
        return self.process is None or self.process.poll() is not None

    def wait(self, timeout: float = 600.0) -> None:
        """Until the check ends, or `timeout` seconds; from a worker only."""
        if self.process is None:
            return
        try:
            self.process.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            pass

    def stop(self) -> None:
        if self.done():
            return
        try:
            os.killpg(self.process.pid, signal.SIGTERM)
        except OSError:
            pass


def ask() -> Report | None:
    """`gotg complete updates`: the cached answer, in a moment. None when the
    client is missing, hung, failed, or too old to know the question."""
    out = client.ask(["complete", "updates"], timeout=ASK_TIMEOUT)
    return None if out is None else parse(out)
