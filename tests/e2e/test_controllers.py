"""The controller requirement over a game, against a real daemon and real devices.

Every game starts its own danstick daemon, nobody seated, and a pad becomes a
player by being picked up and held over the game. Keeping danstick listening
for that hold is the overlay's (`gotg-killswitch`, src/seating.rs); these tests
run a stand-in for its `seating` rule beside an SDL reader of danstick's
clones, the way a game reads them, against a daemon of their own and
controllers made out of /dev/uinput. The picker is plain SDL and reads every
pad (`test_any_pad_drives_the_picker_with_no_danstick_at_all`). Nothing is
mocked, deliberately: every bug this suite was written after lived in the gap
between what the code believed about SDL and what SDL does.

Run them on the cluster (`nix run .#controllers-cluster`), or with
`nix run .#test-controllers`, which brings danstick and a pygame.
GOTG_E2E_REQUIRE=1 turns "cannot run here" into a failure.
"""

from __future__ import annotations

import struct
import time

from danstick_client import Danstick
from fakepad import ABS_X, BTN_EAST, BTN_SELECT, BTN_SOUTH, BTN_START, BTN_TL, BTN_TR, FakePad, kernel_names

from gotg_ui import config, pads

# Long enough for a daemon scan (1s), a hold (0.25s) and a republish, with the
# slack a loaded machine needs. Tests wait for a condition, not for this.
PATIENCE = 12.0

# How long a hold takes to claim a seat: the theme's length, which the client
# exports to the daemon as DANSTICK_HOLD_SECONDS and the overlay sends on every
# `seating`. Read from the same place rather than written down here, because
# it used to be a flat 0.7 s -- comfortably past danstick's own quarter second
# -- and then pairing started asking for a second and a half, and every test
# that seated a pad stopped seating one.
PAIR_HOLD = float(config.get("theme.timeouts.pair_hold", 1.5))

# Long enough to claim a seat, with a little over for the trip to the daemon.
PAIR = PAIR_HOLD + 0.6

# Seats the overlay asks for before danstick has said how many it has
# (seating.rs's SLOTS).
SLOTS = 4


class Listening:
    """The overlay's half of pairing, line for line with seating.rs.

    `gotg-killswitch` keeps danstick's `seating` open over every game. The
    overlay is a Rust program the test image does not carry, so its rule is
    here: ask on each connection, and again only when a `state`
    says danstick stopped listening while a seat is free and no session is
    open. Asking more often than that is not harmless -- a second `seating`
    with a different hold drops every hold in flight.
    """

    def __init__(self, hold: float = PAIR_HOLD):
        self.hold = hold
        self.slots = SLOTS
        self.asked = False
        self.refused = False

    def lost(self) -> None:
        self.asked = False

    def apply(self, event: dict) -> None:
        kind = event.get("event")
        if kind == "state":
            slots = event.get("slots")
            if isinstance(slots, int) and slots > 0:
                self.slots = slots
            seated = [p for p in event.get("players") or [] if isinstance(p, dict)]
            free = len(seated) < self.slots
            if event.get("seating") is False and free and event.get("state") != "assigning":
                self.asked = False
        elif kind == "error" and event.get("message") == 'unknown command "seating"':
            self.refused = True

    def wanted(self) -> dict | None:
        if self.refused or self.asked:
            return None
        self.asked = True
        return {"cmd": "seating", "open": True, "players": self.slots, "hold": self.hold}


class Room:
    """A game's room, one frame at a time: the overlay keeping `seating` open,
    and an SDL reader opening danstick's clones as they are published."""

    def __init__(self, socket_path, sdl):
        self.sdl = sdl
        self.danstick = Danstick(socket_path)
        assert self.danstick.connect(), "the room could not reach the test daemon"
        self.listening = Listening()
        self.sticks = pads.init()
        self.sent: list[dict] = []
        self.pressed: list[str] = []
        self.progress_seen = 0.0

    def frame(self) -> None:
        for event in self.danstick.poll():
            self.listening.apply(event)
            if event.get("event") == "progress":
                try:
                    self.progress_seen = max(self.progress_seen, float(event.get("frac") or 0.0))
                except (TypeError, ValueError):
                    pass
        listen = self.listening.wanted()
        if listen is not None:
            self.sent.append(listen)
            self.danstick.send(listen)

        for event in self.sdl.event.get():
            # Exactly what app.py does with a pad arriving or leaving: danstick
            # publishing a clone is a device this program has never opened.
            if event.type == self.sdl.JOYDEVICEADDED:
                self.sticks.add(event.device_index)
                continue
            if event.type == self.sdl.JOYDEVICEREMOVED:
                self.sticks.remove(event.instance_id)
                continue
            name = pads.button(event)
            if name is not None:
                self.pressed.append(name)

    def run(self, seconds: float) -> None:
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.frame()
            time.sleep(0.02)

    def until(self, done, seconds: float = PATIENCE) -> bool:
        """Frames until something is true, or the patience runs out."""
        end = time.monotonic() + seconds
        while time.monotonic() < end:
            self.frame()
            if done(self):
                return True
            time.sleep(0.02)
        return False

    @property
    def players(self) -> list[dict]:
        return self.danstick.players

    def seated(self, player: int) -> bool:
        return any(p.get("player") == player for p in self.players)

    def claim(self, pad: FakePad, player: int, tries: int = 3) -> bool:
        """Hold until this pad is seated as `player`, the way a person does.

        Once is usually enough. It is not when the hold lands while the daemon
        is republishing the *previous* seat and has not yet reopened the other
        pads for seating -- the press happens before anything is reading, and
        a press nobody read cannot be claimed however long it is held. A
        person just holds again; so does this. Single-pad tests still hold
        once, so that path stays strict.
        """
        for _ in range(tries):
            # Frames while the button is down, not only after: `progress` is
            # what fills the ring and it arrives during the hold. A helper
            # that slept through it left nothing to draw it from and the test
            # with nothing to prove.
            pad.down(BTN_SOUTH)
            self.run(PAIR)
            pad.up(BTN_SOUTH)
            if self.until(lambda p: p.seated(player), seconds=4.0):
                return True
        return False

    def close(self) -> None:
        self.danstick.close()


# --- the requirement --------------------------------------------------------


def test_a_game_opens_with_no_controllers(daemon, sdl):
    """Nothing is seated until somebody claims a seat, however much is plugged in."""
    with FakePad("E2E Xbox Pad"):
        room = Room(_socket(daemon), sdl)
        room.run(1.0)

        assert room.players == [], "a pad was seated without anybody holding anything"
        assert room.danstick.status_word != "assigning", "a session opened with nobody asking"
        room.close()


def test_holding_a_button_over_the_game_claims_player_one(daemon, sdl):
    """No screen to find, no session, no pairing detour: hold a button, be player one."""
    with FakePad("E2E Xbox Pad") as pad:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        # Asked, with the theme's hold. Perhaps twice: the `state` answering
        # the client's own `status` can arrive after the first ask and still
        # say "not listening", which is the overlay's cue to ask again -- the
        # same hold, so no hold in flight is dropped.
        asked = {"cmd": "seating", "open": True, "players": SLOTS, "hold": PAIR_HOLD}
        assert room.sent and all(command == asked for command in room.sent), (
            f"danstick was not asked to listen for a {PAIR_HOLD}s hold: {room.sent}"
        )

        # Patiently: while seating is open the daemon spends its loop
        # rescanning, and a hold can reach nobody. See
        # docs/requests/seating-costs-the-game-its-input.md.
        assert room.claim(pad, 1), "holding a button seated nobody"

        assert room.progress_seen > 0, "nothing filled the ring while the button was held"
        assert "danstick Player 1" in kernel_names(), "danstick seated a player but published no pad"
        assert [p["player"] for p in room.players] == [1], f"one hold, seats {room.players}"
        room.close()


def test_and_that_controllers_clone_carries_its_presses(daemon, sdl):
    """The other half: once danstick has published it, its presses reach the game."""
    with FakePad("E2E Xbox Pad") as pad:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        pad.hold(BTN_SOUTH, PAIR)
        assert room.until(lambda p: p.seated(1)), "holding a button seated nobody"
        room.run(1.0)          # let SDL announce the clone; the loop opens it

        room.pressed.clear()
        pad.tap(BTN_SOUTH)
        room.run(0.6)
        assert room.pressed == ["a"], (
            f"one press on a seated controller should be one A, got {room.pressed}"
        )

        room.pressed.clear()
        pad.tap(BTN_START)
        room.run(0.6)
        assert room.pressed == ["start"]
        room.close()


def test_a_second_controller_becomes_player_two(daemon, sdl):
    """Which is the numbering the games are bound against: player N is the Nth to hold."""
    with FakePad("E2E Xbox Pad") as first, FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)

        assert room.claim(first, 1), "the first pad took no seat"
        assert room.claim(second, 2), "the second pad took no seat"

        numbered = sorted(p["player"] for p in room.players)
        assert numbered == [1, 2]
        nodes = {p["player"]: p.get("node") for p in room.players}
        assert nodes[1] != nodes[2], "two seats, one controller -- danstick seated the same pad twice"
        assert {"danstick Player 1", "danstick Player 2"} <= set(kernel_names())
        room.close()


def test_a_hold_under_seating_never_opens_a_session(daemon, sdl):
    """A session grabs every pad and takes the screen. That is the detour, and it is gone.

    Nothing over the game asks for one -- the overlay sends `seating` and
    nothing else -- and a hold under `seating` claims a seat without danstick
    opening one of its own (DANSTICK_NO_AUTOSETUP keeps it from walking an
    unmapped pad here; the overlay's `map` is a pad's, not a session).
    """
    with FakePad("E2E Xbox Pad") as pad:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        pad.hold(BTN_SOUTH, PAIR)
        room.until(lambda p: p.seated(1))
        room.run(0.5)

        assert room.seated(1), "holding a button seated nobody"
        assert all(command["cmd"] == "seating" for command in room.sent), (
            f"something other than seating was sent: {room.sent}"
        )
        daemon.drain(0.5)
        assert "assigning" not in daemon.states, (
            "a session was opened -- the pairing screen is back"
        )
        room.close()


def test_any_pad_drives_the_picker_with_no_danstick_at_all(sdl):
    """The picker is plain SDL: no daemon anywhere, and a pad it has never seen moves it."""
    with FakePad("E2E Xbox Pad") as pad:
        sticks = pads.init()
        # SDL announces the pad a moment after it exists, and the picker opens it on that announcement.
        end = time.monotonic() + 1.0
        while time.monotonic() < end:
            for event in sdl.event.get():
                if event.type == sdl.JOYDEVICEADDED:
                    sticks.add(event.device_index)
            time.sleep(0.02)
        heard = []
        for _ in range(4):
            pad.tap(BTN_SOUTH)
            time.sleep(0.1)
            for event in sdl.event.get():
                if event.type == sdl.JOYDEVICEADDED:
                    sticks.add(event.device_index)
                elif (name := pads.button(event)) is not None:
                    heard.append(name)
        assert heard and set(heard) == {pads.A}, f"four taps of A drove the picker as {heard}"
        sticks.close_all()


def _socket(daemon):
    """Where this test's daemon listens, as the client wants it."""
    from pathlib import Path

    return Path(daemon.path)



def test_a_controller_can_still_join_with_nobody_on_the_socket(daemon, sdl):
    """Any time in a game: a hold seats you even with nothing on the socket.

    Over a game the overlay is on the socket, asking again whenever danstick
    stops listening; this is the floor under that. The client that asked
    danstick to listen disconnects, the observer disconnects, and a pad is
    held with nobody on the socket at all: seating stays open by itself.
    """
    from conftest import Daemon

    with FakePad("E2E Xbox Pad") as first, FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        first.hold(BTN_SOUTH, PAIR)
        assert room.until(lambda p: p.seated(1))
        room.close()          # the overlay goes
        daemon.close()          # and nothing else is on the socket
        time.sleep(0.5)

        second.hold(BTN_SOUTH, PAIR)
        time.sleep(2.0)

        later = Daemon(daemon.path)
        try:
            numbered = sorted(p["player"] for p in later.players)
        finally:
            later.close()
        assert numbered == [1, 2], f"a pad held mid-game took no seat: {numbered}"
        assert "danstick Player 2" in kernel_names()


def test_a_controller_switched_on_after_seating_opened_takes_a_seat(daemon, sdl):
    """The second player turned their pad on during the launch gate and could
    not join, because a session's pads are fixed when it opens. There is no
    session and no gate now; `seating` is opened once, when the overlay
    connects, and has to keep finding pads that did not exist then -- a pad
    switched on mid-level is the same case."""
    with FakePad("E2E Xbox Pad") as first:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        assert room.claim(first, 1), "the first pad took no seat"

        # Only now does the second controller exist.
        with FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
            room.run(1.5)                 # danstick's scan finds it
            assert room.claim(second, 2), "a controller switched on after seating opened took no seat"
        room.close()


# --- every session starts unseated ------------------------------------------


def test_a_new_game_opens_with_nobody_seated_whatever_danstick_remembers(daemon, sdl, monkeypatch):
    """Start a game: nobody is seated until somebody holds a button.

    The daemon the fixture started remembers a seat, as the last game's would.
    The next game's `ensure-daemon --fresh --follow <its pid>` (danstick.sh)
    replaces it with one that does not (docs/requests/session-daemon.md).
    """
    import os
    import signal

    from danstick_client import ensure_daemon

    with FakePad("E2E Xbox Pad") as pad:
        earlier = Room(_socket(daemon), sdl)
        earlier.run(1.0)
        pad.hold(BTN_SOUTH, PAIR)
        assert earlier.until(lambda p: p.seated(1))
        earlier.close()

        # The next game asking for its daemon, against this one.
        for key, value in daemon.env.items():
            monkeypatch.setenv(key, value)
        # Set rather than deleted, so monkeypatch has something to restore:
        # ensure_daemon writes "1" here on success, and a delenv of an absent
        # key would leave that for every test after this one.
        monkeypatch.setenv("DANSTICK_SKIP_DAEMON_CHECK", "0")
        assert ensure_daemon(fresh=True, follow=os.getpid()) is None
        for _ in range(40):
            if os.path.exists(daemon.path):
                break
            time.sleep(0.25)

        room = Room(_socket(daemon), sdl)
        try:
            room.run(1.5)
            assert room.players == [], (
                f"the session opened with seats already taken: {room.players}"
            )
            assert room.danstick.state.get("following") == os.getpid(), (
                "the daemon is not following the game"
            )
            # And the seat is still there for the taking: the same pad, held
            # again, is player one again.
            pad.hold(BTN_SOUTH, PAIR)
            assert room.until(lambda p: p.seated(1)), "the fresh daemon seated nobody"
        finally:
            fresh_pid = room.danstick.state.get("pid")
            room.close()
            if isinstance(fresh_pid, int):
                try:
                    os.kill(fresh_pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass


# --- the keyboard as a player -------------------------------------------------


def test_the_keyboard_takes_a_seat_when_asked(daemon, sdl):
    """danstick answers this command with a seat named Keyboard, icon keyboard,
    in the next free slot. It was a strict xfail against
    docs/requests/keyboard-as-a-player.md until danstick answered it, which is
    how the marker came off: the suite failed for passing.
    """
    with FakePad("E2E Xbox Pad") as pad:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        pad.hold(BTN_SOUTH, PAIR)
        assert room.until(lambda p: p.seated(1))

        room.danstick.seat_keyboard()
        seated = room.until(
            # "Keyboard and Mouse", icon keyboard-mouse since danstick afe321d;
            # `keyboard` is the flag that does not change with the name.
            lambda p: any(pl.get("player") == 2 and pl.get("keyboard") for pl in p.players),
            seconds=4.0,
        )
        assert seated, f"danstick seated no keyboard: {room.players}"
        room.close()


# --- how fast a press reaches the game -----------------------------------------
#
# Melee felt like treacle: a jagged stick and buttons that answered late. It
# was not the port and not the pad -- danstick rescans every input device on
# every 20 ms tick while seating is open, one scan costs about 100 ms here (a
# udev walk plus a liveness probe of every hidraw node), and the forwarding
# waited behind it. These are the numbers, taken through a real clone, so it
# cannot come back quietly.

EVENT = struct.Struct("llHHi")          # struct input_event on 64-bit
EV_KEY_T, EV_ABS_T = 0x01, 0x03

# A frame at 60 Hz is 16.7 ms and a press should be nowhere near it. Generous
# against a busy machine; the number seen with seating closed is 0.03 ms.
A_FRAME_MS = 16.7


def _clone_node(player: int = 1) -> str | None:
    block = None
    with open("/proc/bus/input/devices") as devices:
        for line in devices:
            if line.startswith('N: Name="'):
                block = line.split('"')[1]
            elif line.startswith("H: Handlers=") and block == f"danstick Player {player}":
                for handler in line.split("=", 1)[1].split():
                    if handler.startswith("event"):
                        return f"/dev/input/{handler}"
    return None


def _drain(fd: int) -> list[tuple[int, int, int]]:
    import os

    out = []
    try:
        data = os.read(fd, EVENT.size * 256)
    except BlockingIOError:
        return out
    for at in range(0, len(data), EVENT.size):
        _, _, kind, code, value = EVENT.unpack_from(data, at)
        out.append((kind, code, value))
    return out


def _percentile(values: list[float], fraction: float) -> float:
    ordered = sorted(values)
    return ordered[min(len(ordered) - 1, int(len(ordered) * fraction))]


def _tap_latencies(pad: FakePad, fd: int, taps: int = 80) -> list[float]:
    """Milliseconds from writing a press to reading it on the clone."""
    import select

    out: list[float] = []
    _drain(fd)
    for turn in range(taps):
        value = 1 if turn % 2 == 0 else 0
        sent = time.monotonic()
        pad.down(BTN_SOUTH) if value else pad.up(BTN_SOUTH)
        end = sent + 0.6
        while time.monotonic() < end:
            if select.select([fd], [], [], 0.001)[0]:
                arrived = time.monotonic()
                if any(k == EV_KEY_T and c == BTN_SOUTH and v == value for k, c, v in _drain(fd)):
                    out.append((arrived - sent) * 1000)
                    break
        time.sleep(0.008)
    return out


def _seat_and_open_clone(daemon, sdl, pad: FakePad):
    """Seat the pad by a hold, then open the clone danstick published for it."""
    import os

    room = Room(_socket(daemon), sdl)
    room.run(1.0)
    pad.hold(BTN_SOUTH, PAIR)
    assert room.until(lambda p: p.seated(1)), "the pad took no seat"
    node = None
    end = time.monotonic() + 8.0
    while time.monotonic() < end and node is None:
        node = _clone_node()
        time.sleep(0.2)
    assert node, "danstick seated the pad but published no clone"
    time.sleep(0.5)
    return room, os.open(node, os.O_RDONLY | os.O_NONBLOCK)


def test_a_press_reaches_the_game_inside_a_frame(daemon, sdl):
    """With seating closed: the floor under the next two.

    Nothing in a session closes seating any more -- gotg-seat used to as it
    handed over to the game, and the overlay now keeps it open over every
    game (the mid-game test below). A press slow with nothing else going on is
    danstick's forwarding itself rather than its scan, and this says which.
    """
    import os

    with FakePad("PERF Pad") as pad:
        room, fd = _seat_and_open_clone(daemon, sdl, pad)
        try:
            # Closed by hand; nothing in GOTG sends this.
            room.danstick.send({"cmd": "seating", "open": False})
            time.sleep(1.0)
            latencies = _tap_latencies(pad, fd)
            assert len(latencies) > 60, f"only {len(latencies)} presses arrived at all"
            p95 = _percentile(latencies, 0.95)
            assert p95 < A_FRAME_MS, (
                f"a press took {p95:.1f} ms to reach the game (p50 "
                f"{_percentile(latencies, 0.5):.1f}, max {max(latencies):.1f}); "
                "a frame is 16.7 ms"
            )
        finally:
            os.close(fd)
            room.close()


def test_the_stick_loses_nothing_on_the_way_through(daemon, sdl):
    """Every value the pad sends is a value the game sees, in order.

    A stick that arrives quantised is a stick that feels jagged, and a
    decompiled port reads the axis straight. Seating is left open, as the
    overlay leaves it for the length of a game: it used to be closed here,
    because gotg-seat closed it, and so the stick was never measured the way
    it is now played.
    """
    import os
    import select

    with FakePad("PERF Pad") as pad:
        room, fd = _seat_and_open_clone(daemon, sdl, pad)
        try:
            time.sleep(1.0)

            def drain_all() -> list[int]:
                """Everything waiting, not one bufferful: a reader that falls
                behind loses events to the kernel's own queue, and that is the
                reader's fault rather than danstick's."""
                got: list[int] = []
                while select.select([fd], [], [], 0)[0]:
                    batch = _drain(fd)
                    if not batch:
                        break
                    got += [v for k, c, v in batch if k == EV_ABS_T and c == ABS_X]
                return got

            drain_all()
            sent = [-30000 + step * 61 for step in range(400)]
            seen: list[int] = []
            for value in sent:
                pad.axis(ABS_X, value)
                time.sleep(0.005)                      # 200 Hz, a fast pad's rate
                seen += drain_all()
            time.sleep(0.4)
            seen += drain_all()

            assert seen, "the stick reached the game not at all"
            # From the first position that arrives, every one after it must.
            # The window before that is the clone still being published and
            # this reader still being the only one watching it.
            start = sent.index(seen[0])
            expected = sent[start:]
            assert seen == expected, (
                f"the stick arrived changed: {len(expected)} sent from the first seen, "
                f"{len(seen)} arrived, first difference at "
                f"{next((i for i, (a, b) in enumerate(zip(seen, expected, strict=False)) if a != b), len(seen))}"
            )
            assert len(seen) > len(sent) * 0.8, (
                f"only {len(seen)} of {len(sent)} stick positions arrived at all"
            )
        finally:
            os.close(fd)
            room.close()


def test_a_pad_can_join_mid_game_without_costing_the_game_its_input(daemon, sdl):
    """Seating open, as the overlay keeps it for the length of every game.

    Seating open is what lets a second player join in the middle of a level.
    It used to cost about 100 ms a press, so gotg-seat closed it before the
    game started -- the one thing GOTG gave up to get the latency back. danstick
    throttled its scan, this strict xfail turned into an XPASS, and the close
    went; now nothing closes it at all, so this is the latency a game has.
    """
    import os

    with FakePad("PERF Pad") as pad:
        room, fd = _seat_and_open_clone(daemon, sdl, pad)
        try:
            # Asked again, as the overlay asks after a claim: the same hold,
            # so it changes nothing but proves the point.
            room.danstick.send(Listening().wanted())
            time.sleep(1.0)
            latencies = _tap_latencies(pad, fd)
            assert len(latencies) > 60, f"only {len(latencies)} presses arrived at all"
            p95 = _percentile(latencies, 0.95)
            assert p95 < A_FRAME_MS, (
                f"with seating open a press took {p95:.1f} ms (p50 "
                f"{_percentile(latencies, 0.5):.1f}); a frame is 16.7 ms"
            )
        finally:
            os.close(fd)
            room.close()


def test_a_seat_takes_the_hold_that_was_asked_for(daemon, sdl):
    """A quarter second was danstick's, and it was too quick.

    Picking a controller up, or resting a thumb on one while reading the
    screen, claimed a seat nobody meant to claim. danstick now takes the length
    on the `seating` command (98fd757), which the overlay sends with the
    theme's `pair_hold`; this is that asked for and measured through the
    daemon, because a field a daemon ignores looks exactly like a field that
    works.
    """
    assert PAIR_HOLD >= 1.0, f"this test is about a deliberate hold, not {PAIR_HOLD}s"

    with FakePad("E2E Xbox Pad") as pad:
        daemon.send(Listening().wanted())
        daemon.drain(1.0)

        # Well past danstick's own default, and well short of what was asked for.
        pad.hold(BTN_SOUTH, 0.6)
        assert daemon.wait_for("claim", seconds=1.5) is None, (
            "a hold shorter than the one asked for still took a seat"
        )

        # And the length actually asked for does claim one. Twice, because a
        # hold can be missed outright while seating rescans every device --
        # docs/requests/seating-costs-the-game-its-input.md.
        claimed = None
        for _ in range(3):
            pad.hold(BTN_SOUTH, PAIR_HOLD + 1.0)
            claimed = daemon.wait_for("claim", seconds=3.0)
            if claimed is not None:
                break
        assert claimed is not None, f"a hold of {PAIR_HOLD + 1.0}s took no seat"
        assert claimed.get("player") == 1


# --- two people pairing at once -----------------------------------------------
#
# One person pairing is a fraction. Two is a queue: both fills have to be on
# screen, and the seats have to go out in the order the buttons went down --
# not in the order the pads were plugged in, which is what the daemon used to
# do and what nobody on a sofa can see. danstick names the pad on every
# `progress` now (`frac`, `name`, `node`, `player`) and says `frac: 0` when
# one lets go; these are that, end to end, with two real pads.


def _progress_by_node(daemon, seconds: float) -> dict[str, list[float]]:
    """Every `progress` reading of the last `seconds`, by the pad it names."""
    found: dict[str, list[float]] = {}
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        for event in daemon.drain(0.1):
            if event.get("event") != "progress":
                continue
            found.setdefault(str(event.get("node") or ""), []).append(float(event.get("frac", 0)))
    return found


def test_two_pads_holding_at_once_are_two_fills(daemon, sdl):
    """Both people see themselves, and the readings say which is which.

    Anonymous readings -- one `frac` per pad per tick with no pad on it --
    arrive as a single fill jumping between two values, which is what this
    looked like before danstick named them.
    """
    with FakePad("E2E Xbox Pad") as first, FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
        daemon.send({"cmd": "seating", "open": True, "players": 4, "hold": 1.5})
        daemon.drain(0.5)

        first.down(BTN_SOUTH)
        time.sleep(0.2)
        second.down(BTN_SOUTH)
        readings = _progress_by_node(daemon, 1.0)
        first.up(BTN_SOUTH)
        second.up(BTN_SOUTH)

        named = {node: fracs for node, fracs in readings.items() if node}
        assert len(named) == 2, f"two pads holding gave {len(named)} fills: {readings}"
        for node, fracs in named.items():
            assert max(fracs) > 0, f"{node} filled nothing"
            assert fracs == sorted(fracs), f"{node}'s fill went backwards: {fracs}"



def test_the_seat_goes_to_whoever_pressed_first(daemon, sdl):
    """Not to whichever pad was plugged in first, which is what the daemon
    used to do when two holds finished in the same tick.

    It was a strict xfail until danstick bf6606d: the first claim's
    `seating.reset()` cleared the other pad's hold, and a button already down
    sends no new edge to restart it.
    """
    with FakePad("E2E Xbox Pad") as first, FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
        daemon.send({"cmd": "seating", "open": True, "players": 4, "hold": 1.0})
        daemon.drain(0.5)
        daemon.seen.clear()

        # The second pad first, by a clear margin, so "press order" and "pad
        # order" disagree and the answer says which one won.
        second.down(BTN_SOUTH)
        time.sleep(0.35)
        first.down(BTN_SOUTH)
        claims = []
        end = time.monotonic() + 6.0
        while time.monotonic() < end and len(claims) < 2:
            for event in daemon.drain(0.2):
                if event.get("event") == "claim":
                    claims.append(event)
        second.up(BTN_SOUTH)
        first.up(BTN_SOUTH)

        assert len(claims) == 2, f"two holds, {len(claims)} claims: {claims}"
        assert claims[0]["name"] == "E2E Other Pad", f"the earlier press did not go first: {claims}"
        assert claims[0]["player"] == 1 and claims[1]["player"] == 2


def test_letting_go_loses_the_place_and_says_so(daemon, sdl):
    """A release is a reading of its own -- `frac: 0` for that pad -- because
    silence cannot say *which* of two pads stopped. And the seat that hold was
    filling towards goes to whoever does finish."""
    with FakePad("E2E Xbox Pad") as first, FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second:
        daemon.send({"cmd": "seating", "open": True, "players": 4, "hold": 1.5})
        daemon.drain(0.5)
        daemon.seen.clear()

        first.down(BTN_SOUTH)
        time.sleep(0.2)
        second.down(BTN_SOUTH)
        time.sleep(0.5)
        first.up(BTN_SOUTH)          # gives up its place

        released = None
        end = time.monotonic() + 2.0
        while time.monotonic() < end and released is None:
            for event in daemon.drain(0.2):
                if event.get("event") == "progress" and float(event.get("frac", 1)) == 0.0:
                    released = event
        assert released is not None, "letting go said nothing at all"
        assert "E2E Xbox Pad" in str(released.get("name")), f"the wrong pad was said: {released}"

        claimed = daemon.wait_for("claim", seconds=6.0)
        second.up(BTN_SOUTH)
        assert claimed is not None, "the pad that kept holding never took a seat"
        assert claimed["name"] == "E2E Other Pad"
        assert claimed["player"] == 1, "the seat the other pad gave up was not the one taken"


def _write_thin_profile(daemon, name: str) -> None:
    """The Deck's file from 2026-12-20: a walk ended three presses in, A on the third key."""
    import json
    import re
    from pathlib import Path

    walk = {"layout": "generic", "buttons": {
        "a": {"kind": "button", "index": 2},
        "b": {"kind": "button", "index": 0},
        "x": {"kind": "button", "index": 1},
    }}
    signature = f"045e:028e:{name}"
    devices = Path(daemon.env["XDG_DATA_HOME"]) / "danstick" / "devices"
    devices.mkdir(parents=True, exist_ok=True)
    (devices / (re.sub(r"[^A-Za-z0-9._-]+", "_", signature) + ".json")).write_text(
        json.dumps({"signature": signature, "mappings": {"": walk, "console:generic": walk}})
    )


def test_a_three_control_walk_leaves_the_clone_and_the_chords_whole(daemon, sdl):
    """UI controls can never be unbound: a walk is the game's; the bare clone and the overlay's chords are the pad's."""
    name = "E2E Thin Pad"
    _write_thin_profile(daemon, name)
    with FakePad(name) as pad:
        room = Room(_socket(daemon), sdl)
        room.run(1.0)
        assert room.claim(pad, 1), "holding a button seated nobody"
        room.run(1.0)

        # buttons.py's names; danstick's are only on the `native` watch below.
        for code, wanted in [
            (BTN_SOUTH, pads.A), (BTN_EAST, pads.B), (BTN_TL, pads.LB),
            (BTN_TR, pads.RB), (BTN_SELECT, pads.BACK), (BTN_START, pads.START),
        ]:
            room.pressed.clear()
            pad.tap(code)
            room.run(0.6)
            assert room.pressed == [wanted], f"{code:#x} should be {wanted} on the clone, got {room.pressed}"

        # The overlay's chords and menu read the pad's own controls through `native`.
        daemon.send({"cmd": "native"})
        daemon.drain(0.5)
        heard = set()
        for code in (BTN_TL, BTN_TR, BTN_SELECT, BTN_START):
            pad.down(code)
        for event in daemon.drain(1.0):
            if event.get("event") == "native" and event.get("down"):
                heard.add(event.get("control"))
        for code in (BTN_TL, BTN_TR, BTN_SELECT, BTN_START):
            pad.up(code)
        assert {"leftshoulder", "rightshoulder", "back", "start"} <= heard, (
            f"L+R+Select and L+R+Start must reach the overlay whatever the walk; heard {sorted(heard)}"
        )
        room.close()


# --- a stream host's pads -----------------------------------------------------


def test_only_the_fifth_sunshine_pad_pressed_takes_player_one(daemon):
    """The docked Deck's stream: the host seated four pads nobody held, and the
    pad pressed never got a seat (danstick#22)."""
    daemon.send({"cmd": "seating", "open": True, "players": 4, "arrive": ["Sunshine "]})
    daemon.drain(0.5)
    pads = [FakePad(f"Sunshine pad {n}", 0x045E, 0x0B10 + n) for n in range(1, 5)]
    try:
        end = time.monotonic() + 10.0
        while time.monotonic() < end and len(daemon.players) < 4:
            daemon.drain(0.2)
        assert len(daemon.players) == 4, f"the arriving pads took no seats: {daemon.players}"
        pads.append(FakePad("Sunshine pad 5", 0x045E, 0x0B15))
        assert daemon.wait_for("full", seconds=6.0), "the fifth arrival was not refused with every seat taken"
        pads[4].tap(BTN_SOUTH, 0.1)
        end = time.monotonic() + 6.0
        while time.monotonic() < end and _name_of(daemon.players, 1) != "Sunshine pad 5":
            daemon.drain(0.2)
        assert _name_of(daemon.players, 1) == "Sunshine pad 5", f"player 1 is not the pad pressed: {daemon.players}"
    finally:
        for pad in reversed(pads):
            pad.close()


def _name_of(players: list[dict], player: int) -> str:
    return next((p.get("name", "") for p in players if p.get("player") == player), "")
