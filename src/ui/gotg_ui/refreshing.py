"""Select's Refresh catalog (`gotg refresh`, the grid reloaded from it) and
Check for updates (`gotg update --check`), each on a worker so the grid keeps moving.

The picker read the catalog once at start, so a game imported that day only
showed after a restart. The loop polls `Refresh` and says what it came to on the chip.
"""

from __future__ import annotations

import os
import shutil
import signal
import subprocess
import threading
from collections.abc import Callable
from concurrent.futures import Future
from dataclasses import dataclass

from . import trace, updates
from .catalog import Library
from .launch import gotg_bin

REFRESH_TIMEOUT = 180.0
CHECK_TIMEOUT = 600.0
REAP_SECONDS = 5.0  # a killed client gets this long to exit after each signal
# `gotg refresh --strict`: the library could have moved and did not.
UNREACHABLE = 3

REFRESHING = "Refreshing catalog…"
CHECKING = "Checking for updates…"
UNREACHED = "Can't reach the server — catalog unchanged"
FAILED = "Catalog refresh failed"
NOTHING_NEW = "Catalog up to date"
CHECK_FAILED = "Update check failed"
UP_TO_DATE = "GOTG is up to date"
# Long enough for the slowest job; the loop replaces it when the job ends.
WORKING_SECONDS = max(REFRESH_TIMEOUT, CHECK_TIMEOUT)

# What the drop-down's Update row means for this press.
UPDATE = "update"
CHECK = "check"
# A Refresh runs one job, CATALOG or CHECK; one at a time, as both move the library's lock.
CATALOG = "catalog"


def select_action(report: updates.Report | None, running_root: str | None) -> str:
    """The update the chip offers, else a check for one."""
    if updates.chip(report, running_root) in (updates.UPDATE_AVAILABLE, updates.RESTART_TO_UPDATE):
        return UPDATE
    return CHECK


@dataclass(frozen=True)
class Landed:
    """The catalog stage's result: whether the server answered, and the new
    view when it could be read."""

    code: int | None
    library: Library | None

    @property
    def reached(self) -> bool:
        return self.code != UNREACHABLE

    @property
    def failed(self) -> bool:
        return self.code not in (0, UNREACHABLE) or self.library is None


def added(old: Library, new: Library) -> tuple[str, ...]:
    """The titles in `new` that `old` lacked, in the catalog's order."""
    had = {g.key for g in old.games}
    return tuple(g.title for g in new.games if g.key not in had)


def _gained(landed: Landed, new_titles: tuple[str, ...]) -> str | None:
    """What the catalog stage came to, or None for nothing new."""
    if not landed.reached:
        return UNREACHED
    if landed.failed:
        return FAILED
    if len(new_titles) == 1:
        return f"New: {new_titles[0]}"
    if new_titles:
        return f"{len(new_titles)} new games"
    return None


def done_words(
    landed: Landed, new_titles: tuple[str, ...], report: updates.Report | None, running_root: str | None = None
) -> str | None:
    """The last word, or None to let the report's "Update available" speak:
    an update waiting matters more than a catalog that only moved."""
    gained = _gained(landed, new_titles)
    if landed.reached and not landed.failed and _offered(report, running_root):
        return None
    return gained or NOTHING_NEW


def checked_words(code: int | None, report: updates.Report | None, running_root: str | None = None) -> str | None:
    """Check for updates' last word, or None to let the chip's offer speak."""
    if code != 0:
        return CHECK_FAILED
    return None if _offered(report, running_root) else UP_TO_DATE


def _offered(report: updates.Report | None, running_root: str | None) -> bool:
    # "Restart to update" too: a nix-run picker older than the root was told "GOTG is up to date".
    return select_action(report, running_root) == UPDATE


Runner = Callable[[list[str], float, dict[str, str]], int | None]


class Refresh:
    """One press's work on its own thread: with `reload`, the catalog, read
    again on the worker (parsing five thousand rows is frames); without it,
    the update check. `wait` is the check already running at start, waited
    for so two `flake update`s do not race on one lock. The child runs in
    its own process group at a lower priority, so `stop` can kill it when
    the picker becomes a game."""

    def __init__(
        self,
        reload: Callable[[], Library] | None,
        *,
        wait: Callable[[], None] | None = None,
        run: Runner | None = None,
    ) -> None:
        self.kind = CHECK if reload is None else CATALOG
        # None for a check; `checked` is None for a catalog refresh.
        self.catalog: Future[Landed | None] = Future()
        self.checked: Future[int | None] = Future()
        self._reload = reload
        self._wait = wait
        self._run = run or self._spawn
        self._lock = threading.Lock()
        self._child: subprocess.Popen | None = None
        self._stopped = False
        self._taken = False
        threading.Thread(target=self._work, name="refresh", daemon=True).start()

    def _work(self) -> None:
        try:
            if self._wait is not None:
                self._wait()
            if self._reload is None:
                self.catalog.set_result(None)
                # Every press asks GitHub for gotg's head (updates.sh).
                code = self._run(["update", "--check"], CHECK_TIMEOUT, {"GOTG_UPDATE_REV_TTL": "0"})
                trace.say("refresh-check", code=code)
                self.checked.set_result(code)
                return
            code = self._run(["refresh", "--strict"], REFRESH_TIMEOUT, {})
            try:
                library = self._reload()
            except Exception as error:  # noqa: BLE001 - a bad cache keeps the grid it has
                trace.say("refresh-reload-failed", why=str(error))
                library = None
            trace.say("refresh-catalog", code=code, games=None if library is None else len(library))
            self.catalog.set_result(Landed(code, library))
            self.checked.set_result(None)
        except Exception as error:  # noqa: BLE001 - the grid outlives a broken worker
            trace.say("refresh-failed", why=str(error))
            if not self.catalog.done():
                self.catalog.set_result(Landed(None, None))
            if not self.checked.done():
                self.checked.set_result(None)

    def landed(self) -> Landed | None:
        """The catalog's result, once, the first poll after it lands; never for a check."""
        if self._taken or not self.catalog.done():
            return None
        self._taken = True
        return self.catalog.result()

    def done(self) -> bool:
        return self.checked.done()

    def stop(self) -> None:
        with self._lock:
            self._stopped = True
            child = self._child
        if child is not None and child.poll() is None:
            try:
                os.killpg(child.pid, signal.SIGTERM)
            except OSError:
                pass

    def _spawn(self, argv: list[str], timeout: float, env: dict[str, str]) -> int | None:
        """`gotg <argv>`, its exit code, or None when it could not start or
        was killed for taking too long."""
        # `nice` as a prefix, not a preexec_fn: see updates.Check.
        nice = shutil.which("nice")
        prefix = [nice, "-n", "10"] if nice else []
        with self._lock:
            if self._stopped:
                return None
            try:
                child = subprocess.Popen(  # noqa: S603 - argv is ours, shell=False
                    [*prefix, gotg_bin(), *argv],
                    env={**os.environ, **env},
                    stdin=subprocess.DEVNULL,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
            except OSError:
                return None
            self._child = child
        try:
            return child.wait(timeout=timeout)
        except subprocess.TimeoutExpired:
            _end(child)
            return None


def _end(child: subprocess.Popen) -> None:
    """Kill the child's group and reap it, so a hung client is not left a zombie."""
    for sig in (signal.SIGTERM, signal.SIGKILL):
        try:
            os.killpg(child.pid, sig)
        except OSError:
            pass
        try:
            child.wait(timeout=REAP_SECONDS)
            return
        except subprocess.TimeoutExpired:
            continue
