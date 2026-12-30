"""Two streamed sessions on one host, each with its own client's pad.

docs/streaming-plan.md, "Controllers": a session sees only its own client's
input nodes. Without that, user A's danstick seats user B's pad when B holds
a button -- the e2e pad that landed in a real game, now between two people.

Each session is the real launcher, `gotg-stream-session` (.#stream-session),
with a stand-in for its game in the picker's place, starting danstick as a
game does (`ensure-daemon --fresh --follow <its pid>`, danstick.sh). The fake pads stand for the
pads a streaming backend makes per Moonlight client.
"""

from __future__ import annotations

import json
import os
import select
import shutil
import signal
import subprocess
import sys
import time

import pytest
from fakepad import BTN_SOUTH, FakePad, event_node
from test_controllers import A_FRAME_MS, PAIR_HOLD, SLOTS, _drain, _percentile, _tap_latencies

import gotg_ui

HERE = os.path.dirname(os.path.abspath(__file__))
LAUNCHER = "gotg-stream-session"

# Proposed on the Spike card; DANSTICK_ONLY_DEVICE cannot do it (a name
# substring, and two clients' virtual pads share a name).
INPUTS = "GOTG_STREAM_INPUTS"

# A session's launcher, socket and daemon, on a loaded node.
PATIENCE = 20.0


class LauncherMissing(Exception):
    """No gotg-stream-session to start: .#stream-session is not in this run."""


def _launcher() -> str | None:
    return os.environ.get("GOTG_STREAM_SESSION_BIN") or shutil.which(LAUNCHER)


# Conditional, so the cases run as soon as the image carries the launcher.
needs_launcher = pytest.mark.xfail(
    _launcher() is None,
    reason="waits on .#stream-session: gotg-stream-session is not on PATH (Spike card)",
    raises=LauncherMissing,
    strict=True,
)

waits_on_isolation = pytest.mark.xfail(
    reason=(
        "waits on .#stream-session hiding other clients' nodes: gotg-stream-session gives each "
        f"session its own danstick but no way to hand it only its client's pads ({INPUTS}, "
        "asked on the Spike card), so every daemon on the host is offered every pad"
    ),
    raises=(LauncherMissing, AssertionError),
    strict=True,
)

# A game's half of a session, as far as controllers go: start the session's
# daemon following this pid, then be the pid the session lives by.
STAND_IN = """\
import os, signal, sys
from danstick_client import ensure_daemon
why = ensure_daemon(fresh=True, follow=os.getpid())
if why:
    sys.exit(f"stand-in game: {why}")
signal.pause()
"""


class Session:
    """One `gotg-stream-session --id <id>`, and a client on its danstick."""

    def __init__(self, root, ident: str, room, inputs: tuple[str, ...] = ()):
        launcher = _launcher()
        if launcher is None:
            raise LauncherMissing(LAUNCHER)
        self.id = ident
        home = root / ident
        home.mkdir(parents=True)
        picker = root / "stand-in-picker"
        if not picker.exists():
            picker.write_text(f"#!{sys.executable}\n{STAND_IN}")
            picker.chmod(0o755)
        backend = root / "backend"
        backend.mkdir(mode=0o700, exist_ok=True)

        env = {k: v for k, v in os.environ.items() if not k.startswith("DANSTICK_")}
        env.pop("WAYLAND_DISPLAY", None)
        env.update(
            {
                # The backend's runtime dir; the launcher gives the picker its own.
                "XDG_RUNTIME_DIR": str(backend),
                "XDG_CONFIG_HOME": str(home / "config"),
                "XDG_DATA_HOME": str(home / "data"),
                "XDG_STATE_HOME": str(home / "state"),
                "GOTG_STREAM_DIR": str(root / "sessions"),
                "GOTG_STREAM_USER": ident,
                "GOTG_PICKER": str(picker),
                # Required by the launcher; nothing here draws.
                "DISPLAY": ":e2e",
                "PYTHONPATH": os.pathsep.join([os.path.dirname(os.path.dirname(gotg_ui.__file__)), HERE]),
                # As in the `daemon` fixture: every seat here is claimed by a hold.
                "DANSTICK_NO_AUTOSETUP": "1",
                "DANSTICK_NO_AUTOATTACH": "1",
            }
        )
        if inputs:
            env[INPUTS] = " ".join(inputs)
        self.log = home / "launcher.log"
        with open(self.log, "w") as log:
            self.proc = subprocess.Popen(
                [launcher, "--id", ident, "--backend", "wolf"], env=env, stdout=log, stderr=log
            )

        described = root / "sessions" / ident / "session.json"
        self._until(described.exists, f"{described} never appeared")
        info = json.loads(described.read_text())
        self.pid: int = info["pid"]
        self.runtime: str = info["runtime"]
        room.watch(self.runtime)
        assert self.pid == self.proc.pid, f"session {ident}: the launcher did not exec the picker"
        sock = os.path.join(self.runtime, "danstick", "danstick.sock")
        self._until(lambda: os.path.exists(sock), f"session {ident} never got a danstick socket")
        self.danstick = room.connect(sock)
        self._until(lambda: self.state.get("following") == self.pid, f"session {ident}'s daemon is not its picker's")

    def _until(self, done, why: str) -> None:
        end = time.monotonic() + PATIENCE
        while time.monotonic() < end:
            if done():
                return
            if self.proc.poll() is not None:
                break
            if hasattr(self, "danstick"):
                self.danstick.drain(0.1)
            else:
                time.sleep(0.1)
        raise AssertionError(f"{why}; launcher said: {self.log.read_text().strip()[-400:]!r}")

    @property
    def state(self) -> dict:
        for event in reversed(self.danstick.seen):
            if event.get("event") == "state":
                return event
        return {}

    def listen(self) -> None:
        """What the overlay keeps open in every session."""
        self.danstick.send({"cmd": "seating", "open": True, "players": SLOTS, "hold": PAIR_HOLD})
        self.danstick.drain(0.5)

    def seated(self, name: str) -> bool:
        claims = (e for e in self.danstick.seen if e.get("event") == "claim")
        return any(name in str(e.get("name", "")) for e in claims)

    def end(self) -> None:
        if self.proc.poll() is None:
            self.proc.send_signal(signal.SIGTERM)
            try:
                self.proc.wait(5)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()


@pytest.fixture
def sessions(room, tmp_path):
    """Start a streamed session; each is ended after the test, its daemon reaped by `room`."""
    started: list[Session] = []

    def start(ident: str, inputs: tuple[str, ...] = ()) -> Session:
        session = Session(tmp_path, ident, room, inputs)
        started.append(session)
        return session

    try:
        yield start
    finally:
        for session in started:
            session.end()


def _running(pid: int) -> bool:
    try:
        with open(f"/proc/{pid}/stat") as stat:
            return stat.read().rsplit(")", 1)[1].split()[0] != "Z"
    except (OSError, IndexError):
        return False


def _hold(pad: FakePad, *heard: Session, seconds: float = PAIR_HOLD + 1.5) -> None:
    """Hold long enough to claim a seat, reading every session meanwhile."""
    pad.down(BTN_SOUTH)
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        for session in heard:
            session.danstick.drain(0.05)
    pad.up(BTN_SOUTH)
    for session in heard:
        session.danstick.drain(0.5)


def _offered(session: Session, name: str) -> list[dict]:
    """Every event of this session's daemon that names that pad."""
    return [e for e in session.danstick.seen if e.get("event") != "state" and name in json.dumps(e)]


def _clone_nodes() -> list[str]:
    """Every clone on the host, whichever daemon published it."""
    out, block = [], None
    with open("/proc/bus/input/devices") as devices:
        for line in devices:
            if line.startswith('N: Name="'):
                block = line.split('"')[1]
            elif line.startswith("H: Handlers=") and block and block.startswith("danstick Player "):
                out += [f"/dev/input/{h}" for h in line.split("=", 1)[1].split() if h.startswith("event")]
    return out


@needs_launcher
def test_two_streamed_sessions_get_a_danstick_each(sessions):
    a, b = sessions("stream-a"), sessions("stream-b")
    assert a.runtime != b.runtime
    assert a.danstick.pid != b.danstick.pid, "two sessions are sharing one daemon"
    assert a.state.get("following") == a.pid and b.state.get("following") == b.pid
    assert a.danstick.players == [] and b.danstick.players == [], "a streamed session opened with seats taken"


@needs_launcher
def test_a_streamed_session_that_ends_takes_only_its_own_danstick(sessions):
    a, b = sessions("stream-a"), sessions("stream-b")
    gone, kept = a.danstick.pid, b.danstick.pid
    a.end()
    end = time.monotonic() + 10.0
    while time.monotonic() < end and _running(gone):
        time.sleep(0.1)
    assert not _running(gone), "session A ended and its daemon did not"
    assert _running(kept), "session A ending took session B's daemon with it"
    b.danstick.send({"cmd": "status"})
    assert b.danstick.wait_for("state") is not None, "session B's daemon stopped answering"


@waits_on_isolation
def test_neither_streamed_session_is_offered_the_other_s_pad(sessions):
    with FakePad("Stream Client A Pad") as pad_a, FakePad("Stream Client B Pad", 0x2AAA, 0x5BBB, 1) as pad_b:
        a = sessions("stream-a", (event_node(pad_a.name) or "",))
        b = sessions("stream-b", (event_node(pad_b.name) or "",))
        a.listen()
        b.listen()

        _hold(pad_a, a, b)
        _hold(pad_b, a, b)

        # Each session's own pad must work, or "offered nothing" proves nothing.
        assert a.seated(pad_a.name), f"session A did not seat its own pad: {a.danstick.players}"
        assert b.seated(pad_b.name), f"session B did not seat its own pad: {b.danstick.players}"
        assert not _offered(a, pad_b.name), f"session A was offered B's pad: {_offered(a, pad_b.name)[:3]}"
        assert not _offered(b, pad_a.name), f"session B was offered A's pad: {_offered(b, pad_a.name)[:3]}"


@needs_launcher
def test_a_press_in_one_streamed_session_reaches_its_game_inside_a_frame_and_no_other(sessions):
    """The budget stays where test_controllers puts it, with a second session listening."""
    with FakePad("Stream Client A Pad") as pad_a, FakePad("Stream Client B Pad", 0x2AAA, 0x5BBB, 1):
        a, b = sessions("stream-a"), sessions("stream-b")
        a.listen()
        _hold(pad_a, a)
        assert a.seated(pad_a.name), f"session A did not seat its pad: {a.danstick.players}"
        time.sleep(0.5)

        fds = {node: os.open(node, os.O_RDONLY | os.O_NONBLOCK) for node in _clone_nodes()}
        try:
            for fd in fds.values():
                _drain(fd)
            pad_a.tap(BTN_SOUTH)
            time.sleep(0.3)
            reached = [node for node, fd in fds.items() if any(c == BTN_SOUTH for _, c, _ in _drain(fd))]
            assert len(reached) == 1, f"a press on A's pad reached {len(reached)} clones: {reached}"

            # Now the overlay in B is listening too, as it is over every game.
            b.listen()
            clone = fds[reached[0]]
            latencies = _tap_latencies(pad_a, clone)
            assert len(latencies) > 60, f"only {len(latencies)} presses arrived at all"
            p95 = _percentile(latencies, 0.95)
            assert p95 < A_FRAME_MS, f"with two sessions a press took {p95:.1f} ms; a frame is {A_FRAME_MS} ms"
            others = {node: fd for node, fd in fds.items() if node != reached[0]}
            leaked = [node for node, fd in others.items() if select.select([fd], [], [], 0)[0] and _drain(fd)]
            assert not leaked, f"A's presses reached other clones: {leaked}"
        finally:
            for fd in fds.values():
                os.close(fd)
