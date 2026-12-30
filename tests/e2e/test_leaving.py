"""A game started from the picker ends back in the picker, with its seats.

The picker waits on the client rather than exec'ing into it (launch.py), and
the overlay over the game says which way out was taken (leaving.rs). Here that
runs for real: a stand-in picker (picker_stand_in.py) with the picker's own
daemon start, pad rule and `play_and_wait`; the client's own danstick and
overlay wiring (stub_gotg.sh sources lib/danstick.sh and lib/killswitch.sh);
the real `gotg-killswitch`; a real daemon and fake pads. Only the game is a
stand-in: `sleep`.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import threading
import time

import pytest
from conftest import Daemon, _cannot, _running
from fakepad import ABS_X, ABS_Y, BTN_SELECT, BTN_SOUTH, BTN_START, BTN_TL, BTN_TR, FakePad
from test_controllers import PAIR

HERE = os.path.dirname(os.path.abspath(__file__))

# The stop chord's length for these runs (GOTG_KILLSWITCH_HOLD_MS), and the
# menu chord's, half a second (chords.rs).
CHORD_MS = 1500
MENU_HOLD = 0.9
# The overlay starting over the game: SDL, the socket, its first state.
OVERLAY_UP = 4.0
PATIENCE = 30.0


def _launcher(path: str) -> str:
    """An executable that runs stub_gotg.sh: the image has no /usr/bin/env."""
    bash = shutil.which("bash")
    with open(path, "w") as out:
        out.write(f'#!{bash}\nexec {bash} {HERE}/stub_gotg.sh "$@"\n')
    os.chmod(path, 0o755)
    return path


def _killswitch() -> None:
    if not (os.environ.get("GOTG_KILLSWITCH_BIN") or shutil.which("gotg-killswitch")):
        _cannot("gotg-killswitch is not on PATH")


class Run:
    """The files and environment one launch shares with its stub client."""

    def __init__(self, daemon, tmp_path, **env: str):
        _killswitch()
        self.dir = tmp_path / "e2e"
        (self.dir / "root" / "bin").mkdir(parents=True)
        client = _launcher(str(self.dir / "gotg"))
        os.symlink(client, self.dir / "root" / "bin" / "gotg")
        self.stderr_path = self.dir / "stderr"
        self.env = {
            **os.environ,
            **daemon.env,
            "GOTG_BIN": client,
            "E2E_DIR": str(self.dir),
            "GOTG_KILLSWITCH_HOLD_MS": str(CHORD_MS),
            # So ensure_daemon asks: the latch belongs to whoever ran last.
            "DANSTICK_SKIP_DAEMON_CHECK": "0",
            **env,
        }
        self.env.pop("GOTG_LEAVE", None)
        self.env.pop("DANSTICK_FOLLOW", None)

    def stderr(self) -> str:
        try:
            return self.stderr_path.read_text(errors="replace")
        except OSError:
            return ""

    def game_started(self) -> bool:
        end = time.monotonic() + PATIENCE
        while not (self.dir / "game").exists() and time.monotonic() < end:
            time.sleep(0.1)
        if not (self.dir / "game").exists():
            return False
        time.sleep(OVERLAY_UP)
        return True

    def game_pid(self) -> int:
        return int((self.dir / "game").read_text().strip())


class Session(Run):
    """The stand-in picker as a process, and what it has said."""

    def __init__(self, daemon, tmp_path, **env: str):
        super().__init__(daemon, tmp_path, **env)
        self.go, self.stop = str(self.dir / "go"), str(self.dir / "stop")
        self.said: list[dict] = []
        self.process = subprocess.Popen(
            [sys.executable, os.path.join(HERE, "picker_stand_in.py"), self.go, self.stop],
            env=self.env,
            stdout=subprocess.PIPE,
            stderr=open(self.stderr_path, "w"),  # noqa: SIM115 - closed with the process
            text=True,
        )
        threading.Thread(target=self._read, daemon=True).start()
        ready = self.wait("ready")
        assert ready is not None and ready.get("trouble") is None, f"the picker's daemon: {ready}\n{self.stderr()}"

    def _read(self) -> None:
        for line in self.process.stdout:
            try:
                self.said.append(json.loads(line))
            except ValueError:
                continue

    def wait(self, event: str, where=lambda _e: True, seconds: float = PATIENCE) -> dict | None:
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            for said in list(self.said):
                if said.get("event") == event and where(said):
                    return said
            time.sleep(0.05)
        return None

    def seat(self, pad: FakePad, player: int = 1) -> None:
        """Hold until seated, as a person does, while the picker keeps `seating` open."""
        for _ in range(3):
            pad.hold(BTN_SOUTH, PAIR)
            if self.wait("players", lambda e: player in e["players"], seconds=4.0):
                return
        pytest.fail(f"the pad took no seat in the picker\n{self.stderr()}")

    def start_game(self) -> None:
        open(self.go, "w").close()
        assert self.game_started(), f"the game never started\n{self.stderr()}"

    def close(self) -> None:
        open(self.stop, "w").close()
        try:
            self.process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        game = self.dir / "game"
        if game.exists():
            try:
                os.kill(self.game_pid(), 15)
            except (ProcessLookupError, ValueError):
                pass

    def __enter__(self) -> Session:
        return self

    def __exit__(self, *_exc) -> None:
        self.close()


def _chord(pad: FakePad, buttons: tuple[int, ...], seconds: float) -> None:
    for button in buttons:
        pad.down(button)
    time.sleep(seconds)
    for button in reversed(buttons):
        pad.up(button)


def _stop_chord(pad: FakePad) -> None:
    _chord(pad, (BTN_TL, BTN_TR, BTN_START), CHORD_MS / 1000 + 1.0)


def _menu(pad: FakePad, moves: tuple[tuple[int, int], ...]) -> None:
    """L + R + Select for the menu, the stick to a tile, then A and A again to be sure."""
    _chord(pad, (BTN_TL, BTN_TR, BTN_SELECT), MENU_HOLD)
    time.sleep(0.6)
    for axis, value in moves:
        pad.axis(axis, value)
        time.sleep(0.25)
        pad.axis(axis, 0)
        time.sleep(0.35)
    for _ in range(2):
        pad.tap(BTN_SOUTH, 0.15)
        time.sleep(0.35)


def _back_and_driving(session: Session, pad: FakePad) -> None:
    """The picker is back, player one still seated, and a tap of A moves it."""
    left = session.wait("left")
    assert left is not None, f"the picker never came back\n{session.stderr()}"
    assert left["word"] == "back", f"left by {left['word']}\n{session.stderr()}"
    assert session.wait("players", lambda e: 1 in e["players"]), (
        f"player one lost their seat over the game: {session.said}"
    )
    for _ in range(10):
        pad.tap(BTN_SOUTH, 0.1)
        if session.wait("pressed", lambda e: e["button"] == "a", seconds=0.5):
            break
    else:
        pytest.fail(f"the pad seated before the game does not move the picker after it: {session.said}")


# The tiles with no saves or states offered: Change bindings, Try buttons, Back,
# then Exit on the next row. With no picker waiting, Exit is where Back would be.
RIGHT, DOWN = (ABS_X, 32767), (ABS_Y, 32767)
TO_BACK, TO_EXIT = (RIGHT, RIGHT), (DOWN,)


def test_the_stop_chord_brings_the_picker_back_with_its_seats(daemon, tmp_path):
    # E2E_ASK_DAEMON: the client asks danstick again, as a launch whose
    # identity differs does; following anything but the picker would start a
    # fresh daemon and empty the seat.
    with FakePad("E2E Xbox Pad") as pad, Session(daemon, tmp_path, E2E_ASK_DAEMON="1") as session:
        session.seat(pad)
        session.start_game()
        _stop_chord(pad)
        _back_and_driving(session, pad)
        assert "leaving: back" in session.stderr()
        assert not _running(session.game_pid()), "the game is still running"
        following = session.wait("players", lambda e: e.get("following") is not None, seconds=2.0)
        assert following and following["following"] == session.process.pid


def test_back_to_gotg_from_the_menu_brings_the_picker_back(daemon, tmp_path):
    with FakePad("E2E Xbox Pad") as pad, Session(daemon, tmp_path) as session:
        session.seat(pad)
        session.start_game()
        _menu(pad, TO_BACK)
        _back_and_driving(session, pad)
        assert "leaving: back" in session.stderr()


def test_exit_gotg_ends_the_picker_and_its_daemon(daemon, tmp_path):
    with FakePad("E2E Xbox Pad") as pad, Session(daemon, tmp_path) as session:
        session.seat(pad)
        watcher = Daemon(os.path.join(daemon.env["XDG_RUNTIME_DIR"], "danstick", "danstick.sock"))
        theirs = watcher.pid
        watcher.close()
        assert theirs, "no daemon pid from the picker's daemon"
        session.start_game()
        _menu(pad, TO_EXIT)
        left = session.wait("left")
        assert left is not None and left["word"] == "exit", f"{left}\n{session.stderr()}"
        session.process.wait(timeout=10)
        end = time.monotonic() + 10
        while _running(theirs) and time.monotonic() < end:
            time.sleep(0.1)
        assert not _running(theirs), "the daemon outlived the picker"


def test_the_saves_are_pushed_before_the_picker_comes_back(daemon, tmp_path):
    with FakePad("E2E Xbox Pad") as pad, Session(daemon, tmp_path, E2E_PUSH_SECONDS="3") as session:
        session.seat(pad)
        session.start_game()
        _stop_chord(pad)
        left = session.wait("left")
        assert left is not None and left["word"] == "back", f"{left}\n{session.stderr()}"
        pushed = session.dir / "pushed"
        assert pushed.exists(), f"no push on the way out\n{session.stderr()}"
        assert left["at"] >= float(pushed.read_text()), "the picker came back before the saves were up"


# --- a game with no picker behind it -----------------------------------------


class Alone(Run):
    """`gotg play` from Steam or a terminal: the client with nobody waiting on it."""

    def __init__(self, daemon, tmp_path):
        super().__init__(daemon, tmp_path)
        self.process = subprocess.Popen(
            [self.env["GOTG_BIN"], "play", "n64/usa.e2e"],
            env=self.env,
            stderr=open(self.stderr_path, "w"),  # noqa: SIM115 - closed with the process
            start_new_session=True,
        )
        assert self.game_started(), f"the game never started\n{self.stderr()}"

    def killswitch_argv(self) -> list[str]:
        runtime = f"XDG_RUNTIME_DIR={self.env['XDG_RUNTIME_DIR']}".encode()
        for pid in filter(str.isdigit, os.listdir("/proc")):
            try:
                with open(f"/proc/{pid}/cmdline", "rb") as cmdline:
                    argv = [a.decode() for a in cmdline.read().split(b"\0") if a]
                with open(f"/proc/{pid}/environ", "rb") as environ:
                    if runtime not in environ.read().split(b"\0"):
                        continue
            except OSError:
                continue
            if argv and argv[0].endswith("gotg-killswitch") and "--paint" not in argv:
                return argv
        return []

    def seat(self, pad: FakePad) -> None:
        """Over the game: the overlay keeps `seating` open."""
        path = os.path.join(self.env["XDG_RUNTIME_DIR"], "danstick", "danstick.sock")
        for _ in range(3):
            pad.hold(BTN_SOUTH, PAIR)
            watcher = Daemon(path)
            try:
                if any(p.get("player") == 1 for p in watcher.players):
                    return
            finally:
                watcher.close()
        pytest.fail(f"the pad took no seat over the game\n{self.stderr()}")

    def ended(self) -> bool:
        try:
            self.process.wait(timeout=PATIENCE)
        except subprocess.TimeoutExpired:
            return False
        return True

    def close(self) -> None:
        if self.process.poll() is None:
            os.killpg(self.process.pid, 15)
            self.process.wait(timeout=10)


@pytest.fixture
def alone(daemon, tmp_path):
    run = Alone(daemon, tmp_path)
    try:
        yield run
    finally:
        run.close()


def test_a_game_with_no_picker_offers_no_back_and_its_chord_exits(alone):
    argv = alone.killswitch_argv()
    assert argv, f"no overlay over the game\n{alone.stderr()}"
    assert "--leave" not in argv, f"Back offered with no picker to go back to: {argv}"
    with FakePad("E2E Xbox Pad") as pad:
        alone.seat(pad)
        _stop_chord(pad)
        assert alone.ended(), f"the chord did not stop the game\n{alone.stderr()}"
    assert "leaving: exit" in alone.stderr()


def test_a_game_with_no_picker_has_exit_where_back_would_be(alone):
    # The third tile is Back when a picker waits; with none it is Exit.
    with FakePad("E2E Xbox Pad") as pad:
        alone.seat(pad)
        _menu(pad, TO_BACK)
        assert alone.ended(), f"the menu did not stop the game\n{alone.stderr()}"
    assert "leaving: exit" in alone.stderr()


def test_a_pad_with_no_seat_opens_the_menu_and_takes_a_seat_from_it(alone):
    path = os.path.join(alone.env["XDG_RUNTIME_DIR"], "danstick", "danstick.sock")
    with FakePad("E2E Xbox Pad") as first, FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
        alone.seat(first)
        # Shorter than a hold to join: only the menu can seat it.
        _chord(second, (BTN_TL, BTN_TR, BTN_SELECT), MENU_HOLD)
        time.sleep(0.6)
        second.tap(BTN_SOUTH, 0.1)
        watcher = Daemon(path)
        try:
            end = time.monotonic() + 6.0
            while time.monotonic() < end and not any(p.get("player") == 2 for p in watcher.players):
                watcher.drain(0.2)
            players = watcher.players
        finally:
            watcher.close()
    seated = {p.get("player"): p.get("name") for p in players}
    assert seated.get(2) == "E2E Other Pad", f"the pad in hand took no seat: {players}\n{alone.stderr()}"
