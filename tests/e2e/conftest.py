"""What the controller tests need: a daemon of their own, and SDL.

Every one of these runs against a real danstick daemon and real kernel devices,
because every bug this suite exists for lived in the gap between what the code
believed about SDL and what SDL does. The daemon is a private one -- its own
runtime, config, data and state directories under tmp_path -- so a test never
touches the danstick somebody is playing with, and never inherits its
assignments.

The tests skip when the machine cannot run them, and `GOTG_E2E_REQUIRE=1`
turns those skips into failures. A test that quietly does not run is worse
than no test, so anything that means to enforce this -- CI, a run on the Deck,
a release check -- sets that.
"""

from __future__ import annotations

import json
import os
import shutil
import signal
import socket
import subprocess
import sys
import time

import pytest

sys.path.insert(0, os.path.dirname(__file__))

import fakepad  # noqa: E402
import shards  # noqa: E402

# One line at the end of a run with GOTG_E2E_TIMINGS=1 (the image sets it):
# what each test cost, setup and teardown included, for `durations.json`
# (k8s/controllers/run.py --durations).
TIMINGS_PREFIX = "gotg-e2e-durations "


HERE = os.path.dirname(os.path.abspath(__file__))


def _ours(name: str) -> bool:
    """Whether a test is this directory's: these hooks see the whole session,
    and the unit check runs test_shards.py beside tests/ui."""
    return os.path.exists(os.path.join(HERE, name.partition("::")[0]))


def pytest_collection_modifyitems(config, items):
    """This pod's share of the suite, when the Job split it (shards.py)."""
    share = shards.parse(os.environ.get("GOTG_E2E_SHARD", ""))
    if share is None:
        return
    index, count = share
    names = {item: shards.key(item.nodeid) for item in items}
    mine = set(shards.split((n for n in names.values() if _ours(n)), count, shards.load())[index])
    kept = [item for item in items if names[item] in mine or not _ours(names[item])]
    dropped = [item for item in items if item not in kept]
    if dropped:
        config.hook.pytest_deselected(items=dropped)
        items[:] = kept


_timings: dict[str, float] = {}


def pytest_runtest_logreport(report):
    name = shards.key(report.nodeid)
    if _ours(name):
        _timings[name] = _timings.get(name, 0.0) + report.duration


def pytest_terminal_summary(terminalreporter):
    if _timings and os.environ.get("GOTG_E2E_TIMINGS") == "1":
        rounded = {nodeid: round(seconds, 2) for nodeid, seconds in sorted(_timings.items())}
        terminalreporter.write_line(TIMINGS_PREFIX + json.dumps(rounded, separators=(",", ":")))


def _cannot(why: str) -> None:
    """Skip, unless this run was meant to be the one that proves it."""
    if os.environ.get("GOTG_E2E_REQUIRE") == "1":
        pytest.fail(f"controller e2e cannot run here, and GOTG_E2E_REQUIRE=1: {why}")
    pytest.skip(why)


def _somebody_is_playing() -> str:
    """The real daemon's socket, if one is up -- meaning a person is at a
    picker or a game on this machine right now.

    The fake pads these tests make are real devices, and a real daemon in
    seating mode claims them: one evening it seated "E2E Xbox Pad" as player
    two in the user's own game, mid-level, while the test waited for a claim
    that had gone to the wrong daemon. So the suite does not run beside a
    real one. GOTG_E2E_BESIDE_A_PLAYER=1 overrides, for whoever means it.
    """
    if os.environ.get("GOTG_E2E_BESIDE_A_PLAYER") == "1":
        return ""
    real = os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "danstick", "danstick.sock")
    if os.path.exists(real):
        return f"a danstick daemon is up at {real}: somebody is playing, and the fake pads would join their game"
    return ""


def _preflight() -> None:
    if shutil.which("danstick") is None:
        _cannot("danstick is not on PATH")
    playing = _somebody_is_playing()
    if playing:
        pytest.fail(playing)
    trouble = fakepad.available()
    if trouble:
        _cannot(trouble)


class Room:
    """Daemons a test started some other way than the `daemon` fixture: their
    clients to close and their runtime dirs to reap afterwards."""

    def __init__(self):
        self.clients: list[Daemon] = []
        self.runtimes: list[str] = []

    def connect(self, path: str) -> Daemon:
        client = Daemon(path)
        self.clients.append(client)
        return client

    def watch(self, runtime_dir: str) -> None:
        self.runtimes.append(runtime_dir)


@pytest.fixture
def room():
    """A machine fit for fake pads; every daemon watched here is gone after."""
    _preflight()
    made = Room()
    try:
        yield made
    finally:
        for client in made.clients:
            client.close()
        _wait_gone([pid for runtime in made.runtimes for pid in _reap(runtime)])


@pytest.fixture
def daemon(tmp_path):
    """A danstick of this test's own, and a client connected to it."""
    _preflight()

    home = {
        "XDG_RUNTIME_DIR": str(tmp_path / "run"),
        "XDG_CONFIG_HOME": str(tmp_path / "config"),
        "XDG_DATA_HOME": str(tmp_path / "data"),
        "XDG_STATE_HOME": str(tmp_path / "state"),
        # The two things that would make the test about danstick's own opinions
        # rather than the picker's: a session opened for an unmapped pad, and a
        # seat handed out from a stored mapping. Both off, so every seat in
        # here was claimed by a hold.
        "DANSTICK_NO_AUTOSETUP": "1",
        "DANSTICK_NO_AUTOATTACH": "1",
    }
    for key, value in home.items():
        if key.startswith("XDG"):
            os.makedirs(value, exist_ok=True)
    env = {**os.environ, **home}

    started = subprocess.run(
        ["danstick", "ensure-daemon"], env=env, capture_output=True, text=True, timeout=60
    )
    if started.returncode != 0:
        _cannot(f"danstick would not start: {(started.stderr or started.stdout).strip()[-200:]}")

    path = os.path.join(home["XDG_RUNTIME_DIR"], "danstick", "danstick.sock")
    for _ in range(80):
        if os.path.exists(path):
            break
        time.sleep(0.25)
    else:
        _cannot("danstick started but never bound its socket")

    client = Daemon(path)
    client.env = home
    try:
        yield client
    finally:
        client.close()
        signalled = []
        if client.pid:
            try:
                os.kill(client.pid, signal.SIGTERM)
                signalled.append(client.pid)
            except ProcessLookupError:
                pass
        # And any daemon a test started under this runtime dir since -- the
        # fresh-session test replaces the fixture's with one following this
        # process, and the launch-gate tests did the same with a gate they
        # then killed, the follower needing a moment to notice. A
        # daemon left behind holds the machine's real pads; three of them,
        # from one evening's experiments, were grabbing the user's
        # controllers during his own launch. By runtime dir, never by name:
        # matching argv has killed a user's real daemon from a test before.
        signalled += _reap(home["XDG_RUNTIME_DIR"])
        _wait_gone(signalled)


def _wait_gone(pids: list[int], seconds: float = 5.0) -> None:
    """Until those daemons have exited and their clones with them.

    SIGTERM returns at once and the clones go when the daemon does. The next
    test looked its clone up by name in /proc/bus/input/devices, found this
    test's `danstick Player 1` still there, opened it, and read ENODEV a moment
    later -- three tests at once, when danstick began sending `state` before its
    files and so let the next test get there first.
    """
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        alive = [pid for pid in pids if _running(pid)]
        if not alive and not _clones_listed():
            return
        time.sleep(0.02)


def _running(pid: int) -> bool:
    # A zombie counts as gone: in a pod the orphaned daemon's parent is PID 1,
    # this test run, which never reaps it.
    try:
        with open(f"/proc/{pid}/stat") as stat:
            return stat.read().rsplit(")", 1)[1].split()[0] != "Z"
    except (OSError, IndexError):
        return False


def _clones_listed() -> bool:
    try:
        with open("/proc/bus/input/devices") as devices:
            return any(line.startswith('N: Name="danstick Player ') for line in devices)
    except OSError:
        return False


def _reap(runtime_dir: str) -> list[int]:
    """SIGTERM every danstick-rs whose XDG_RUNTIME_DIR is this test's; their pids."""
    signalled = []
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open(f"/proc/{pid}/comm") as comm:
                if "danstick-rs" not in comm.read():
                    continue
            with open(f"/proc/{pid}/environ", "rb") as environ:
                env = environ.read().split(b"\0")
        except OSError:
            continue
        if f"XDG_RUNTIME_DIR={runtime_dir}".encode() in env:
            try:
                os.kill(int(pid), signal.SIGTERM)
                signalled.append(int(pid))
            except ProcessLookupError:
                pass
    return signalled


class Daemon:
    """The socket half, with the waiting a test needs on top.

    Deliberately not gotg_ui.danstick.Danstick: that is one of the things under
    test, and a test that drove it could not tell a broken client from a
    broken daemon.
    """

    def __init__(self, path: str):
        self.path = path
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.connect(path)
        self.sock.setblocking(False)
        self.buffer = b""
        self.seen: list[dict] = []
        self.pid: int | None = None
        self.env: dict[str, str] = {}
        self.send({"cmd": "status"})
        self.drain(1.0)

    def send(self, message: dict) -> None:
        self.sock.sendall(json.dumps(message).encode() + b"\n")

    def drain(self, seconds: float) -> list[dict]:
        """Everything that arrives in this long. Never raises on quiet."""
        got, end = [], time.monotonic() + seconds
        while time.monotonic() < end:
            try:
                chunk = self.sock.recv(65536)
            except BlockingIOError:
                time.sleep(0.02)
                continue
            if not chunk:
                break
            self.buffer += chunk
            while b"\n" in self.buffer:
                line, self.buffer = self.buffer.split(b"\n", 1)
                if not line.strip():
                    continue
                try:
                    event = json.loads(line)
                except ValueError:
                    continue
                if isinstance(event, dict):
                    if event.get("event") == "state" and isinstance(event.get("pid"), int):
                        self.pid = event["pid"]
                    got.append(event)
                    self.seen.append(event)
        return got

    def wait_for(self, kind: str, seconds: float = 6.0) -> dict | None:
        """The next event of this kind, or None if it never comes."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            for event in self.drain(0.2):
                if event.get("event") == kind:
                    return event
        return None

    @property
    def states(self) -> list[str]:
        return [e.get("state") for e in self.seen if e.get("event") == "state"]

    @property
    def players(self) -> list[dict]:
        for event in reversed(self.seen):
            if event.get("event") == "state":
                return event.get("players") or []
        return []

    def close(self) -> None:
        try:
            self.sock.close()
        except OSError:
            pass


@pytest.fixture
def sdl():
    """pygame, headless, and the picker's own pads module wired to it.

    Module-level bookkeeping is cleared between tests: `pads` holds what it has
    opened in globals, the way the picker does, and a second test inheriting
    the first one's devices would pass for the wrong reason.
    """
    os.environ.setdefault("SDL_VIDEODRIVER", "dummy")
    try:
        import pygame
    except ImportError:
        _cannot("no pygame here -- run this through `nix run .#test-controllers`")

    from gotg_ui import pads

    pygame.init()
    pygame.display.set_mode((64, 64))
    pads._owners.names.clear()
    pads._owners.guids.clear()
    pads._mapped.clear()
    try:
        yield pygame
    finally:
        pygame.quit()
