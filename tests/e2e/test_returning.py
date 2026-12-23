"""A controller that drops out and comes back drives its own seat, and nobody else's.

Three players one evening, the third on an 8BitDo Pro 2 over Bluetooth. The
8BitDo stopped moving its own player and some of its buttons moved player two
instead. A Bluetooth pad drops and returns on its own -- a flat battery, a
walk out of range, the controller's firmware -- and each return is a new
`/dev/input/eventN`, numbered with the lowest free node. danstick keeps a seat
for a pad that goes (`departures.rs` in the overlay says why), so what it has
to get right is wiring the returning pad back to *its* seat and leaving the
other two alone.

This runs that evening with pads made out of /dev/uinput: the seat holders
play, the third pad goes away and comes back, and every pad's press has to
arrive on its own clone and no other.
"""

from __future__ import annotations

import os
import time

from fakepad import BTN_SOUTH, FakePad, event_node
from test_controllers import EV_KEY_T, EVENT, PATIENCE, Picker, _clone_node, _socket

# The 8BitDo Pro 2 as a Bluetooth pad in D-input mode: 8BitDo's vendor id, the
# product id its Bluetooth hidraw rules name (fabiscafe/game-devices-udev), and
# the host adapter's address for `phys`, which is what a Bluetooth pad carries
# there. Not measured from the user's unit: its mode is not known yet, and the
# ids are only what makes it a pad of its own to danstick's signature.
EIGHTBITDO = dict(vendor=0x2DC8, product=0x6003, version=0x0111, phys="e8:47:3a:00:e2:e2")

# danstick checks for a seated pad whose node has gone every 2 s
# (server.rs STALE_CHECK_SECONDS); a return is noticed on the next attach
# scan after that.
REBUILD = 4.0

# Whatever device the kernel makes next takes the dropped pad's node number;
# over an evening that is a clone of danstick's own, or Steam's mirror of one.
STRANGER = dict(name="E2E Stranger Pad", vendor=0x1D6B, product=0x0002, version=1)


def _read_all(fd: int) -> list[tuple[int, int, int]]:
    out = []
    while True:
        try:
            data = os.read(fd, EVENT.size * 256)
        except BlockingIOError:
            return out
        if not data:
            return out
        for at in range(0, len(data), EVENT.size):
            _, _, kind, code, value = EVENT.unpack_from(data, at)
            out.append((kind, code, value))


class Clones:
    """Every player's clone, open for reading, the way a game holds them."""

    def __init__(self, players: list[int]):
        self.players = players
        self.fds: dict[int, int] = {}
        self.nodes: dict[int, str] = {}

    def open(self, seconds: float = PATIENCE) -> None:
        """Resolve each clone by name and open it; after a rebuild, again."""
        self.close()
        end = time.monotonic() + seconds
        while time.monotonic() < end and len(self.nodes) < len(self.players):
            for player in self.players:
                node = _clone_node(player)
                if node and player not in self.nodes:
                    self.nodes[player] = node
            time.sleep(0.1)
        missing = [p for p in self.players if p not in self.nodes]
        assert not missing, f"danstick published no clone for player(s) {missing}"
        for player, node in self.nodes.items():
            self.fds[player] = os.open(node, os.O_RDONLY | os.O_NONBLOCK)

    def stale(self) -> bool:
        """Whether a clone this holds was rebuilt under it (its node went)."""
        return any(_clone_node(player) != node for player, node in self.nodes.items())

    def heard(self, pad: FakePad, button: int = BTN_SOUTH) -> set[int]:
        """The players whose clone saw `pad` press `button`."""
        for fd in self.fds.values():
            _read_all(fd)
        pad.tap(button, 0.08)
        time.sleep(0.5)
        return {
            player
            for player, fd in self.fds.items()
            if any(k == EV_KEY_T and c == button and v == 1 for k, c, v in _read_all(fd))
        }

    def close(self) -> None:
        for fd in self.fds.values():
            os.close(fd)
        self.fds.clear()
        self.nodes.clear()


def _seat_three(daemon, sdl, first: FakePad, second: FakePad, third: FakePad) -> Picker:
    picker = Picker(_socket(daemon), sdl)
    picker.run(1.0)
    assert picker.claim(first, 1), "the first pad took no seat"
    assert picker.claim(second, 2), "the second pad took no seat"
    assert picker.claim(third, 3), "the third pad took no seat"
    return picker


def _each_drives_its_own(clones: Clones, pads: dict[int, FakePad], when: str) -> None:
    for player, pad in pads.items():
        heard = clones.heard(pad)
        assert heard == {player}, (
            f"{when}: player {player}'s pad ({pad.name}) was heard by player(s) "
            f"{sorted(heard) or 'nobody'}, not player {player} alone"
        )


def _returned(picker: Picker, name: str, node: str) -> bool:
    """Whether danstick's roster has `name` seated as player 3 at its new node."""
    for seat in picker.players:
        if seat.get("player") == 3 and seat.get("name") == name:
            return str(seat.get("node", "")).endswith(os.path.basename(node))
    return False


def test_a_pad_that_drops_and_returns_drives_only_its_own_seat(daemon, sdl):
    """danstick's own promise: the seat is kept while the pad is away, and the
    pad walks back into it. Players one and two keep playing throughout."""
    with (
        FakePad("E2E Xbox Pad") as first,
        FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second,
    ):
        third = FakePad("8BitDo Pro 2", **EIGHTBITDO)
        picker = _seat_three(daemon, sdl, first, second, third)
        clones = Clones([1, 2, 3])
        try:
            clones.open()
            _each_drives_its_own(clones, {1: first, 2: second, 3: third}, "before the drop")

            # Out of range. Its node is freed, and the next device made takes the number.
            third.close()
            time.sleep(0.3)
            stranger = FakePad(**STRANGER)
            picker.run(REBUILD)
            assert picker.seated(3), "danstick dropped the seat of a pad that only went out of range"
            assert not clones.stale(), "the other players' clones were rebuilt under the game"
            _each_drives_its_own(clones, {1: first, 2: second}, "while the third pad is away")
            heard = clones.heard(stranger)
            assert not heard, (
                f"a device on the dropped pad's node number was taken for the pad by player(s) {sorted(heard)}"
            )

            # Back, on whatever node is free now.
            third = FakePad("8BitDo Pro 2", **EIGHTBITDO)
            node = event_node("8BitDo Pro 2")
            assert node, "the kernel never listed the returning pad"
            assert picker.until(lambda p: _returned(p, "8BitDo Pro 2", node), seconds=PATIENCE), (
                f"danstick never wired the returning pad ({node}) back to seat 3; roster {picker.players}"
            )
            picker.run(1.0)
            assert not clones.stale(), "the clones were rebuilt under the game when the pad came back"
            _each_drives_its_own(clones, {1: first, 2: second, 3: third}, "after the return")
            assert not clones.heard(stranger), "the stranger drives a seat"
        finally:
            clones.close()
            third.close()
            stranger.close()
            picker.close()


def _recording(picker: Picker) -> list[dict]:
    """Every event the picker reads from here on, kept."""
    seen: list[dict] = []
    poll = picker.danstick.poll

    def wrapped():
        for event in poll():
            seen.append(event)
            yield event

    picker.danstick.poll = wrapped
    return seen


def _gone(seen: list[dict], player: int) -> bool:
    return any(
        e.get("event") == "controller" and e.get("action") == "removed" and e.get("player") == player for e in seen
    )


def test_a_pad_that_returns_to_a_seat_given_up_takes_it_by_a_hold(daemon, sdl):
    """GOTG's flow: the overlay asks `unseat` when danstick says a seated pad
    was removed (killswitch departures.rs), and the pad takes a seat again the
    way any other does, by being held. The two who kept playing are untouched."""
    with (
        FakePad("E2E Xbox Pad") as first,
        FakePad("E2E Other Pad", 0x2AAA, 0x5BBB, 1) as second,
    ):
        third = FakePad("8BitDo Pro 2", **EIGHTBITDO)
        picker = _seat_three(daemon, sdl, first, second, third)
        clones = Clones([1, 2, 3])
        stranger = None
        try:
            clones.open()
            _each_drives_its_own(clones, {1: first, 2: second, 3: third}, "before the drop")

            seen = _recording(picker)
            third.close()
            time.sleep(0.3)
            stranger = FakePad(**STRANGER)
            assert picker.until(lambda p: _gone(seen, 3), seconds=REBUILD), (
                "danstick never said the third pad was removed; the overlay would keep its seat"
            )
            picker.danstick.send({"cmd": "unseat", "player": 3})
            assert picker.until(lambda p: not p.seated(3), seconds=PATIENCE), "seat 3 was not given up"

            third = FakePad("8BitDo Pro 2", **EIGHTBITDO)
            picker.run(1.5)
            assert picker.claim(third, 3), "the returning pad could not take seat 3 by a hold"
            picker.run(1.0)
            clones.open()
            _each_drives_its_own(clones, {1: first, 2: second, 3: third}, "after the return")
        finally:
            clones.close()
            third.close()
            if stranger is not None:
                stranger.close()
            picker.close()
