"""A seated controller's own keyboard is never the keyboard seat, and one press is one move.

Seating is the game's danstick's, so the seat tests run over a `Room`. The
picker has no danstick: one press is one move there because `hush.py` holds
the pad's keyboard.

2026-12-30, after an update: player 1 a Steam Controller Puck, player 2
"Keyboard and Mouse", seated in one join, and the picker moved twice per
d-pad press. The Puck's lizard keyboard had been read for a held space bar
before its pad was known; danstick stopped reading it, never heard the key
come up, and the hold claimed the seat (danstick#60).

The pad and its keyboard are made through uhid so they share a Uniq, which
is how a Bluetooth pad's `Keyboard` collection is known to be the pad's.
"""

from __future__ import annotations

import os
import struct
import time

import pytest
from conftest import _cannot
from fakehid import HAT_CENTRE, HAT_RIGHT, HID_ENTER, HID_RIGHT, HID_SPACE, HidKeyboard, HidPad, available
from fakepad import KEY_RIGHT, KEY_SPACE, FakePad, event_node
from test_controllers import PAIR, Room, _socket

from gotg_ui import pads
from gotg_ui.hush import Hush

UNIQ = "e2:e5:1b:00:00:01"
# Over Bluetooth every device's phys is the adapter's: it ties nothing together.
ADAPTER = "e2:e0:ad:00:00:00"
PAD_NAME = "E2E Sibling Pad"
KEYBOARD_NAME = "E2E Sibling Pad Keyboard"
EVENT = struct.Struct("llHHi")
EV_KEY = 0x01


@pytest.fixture(autouse=True)
def _uhid():
    trouble = available()
    if trouble:
        _cannot(trouble)


class Compositor:
    """What sway would read from a node: whatever nobody has grabbed."""

    def __init__(self, node: str):
        self.fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)

    def pressed(self) -> list[int]:
        codes = []
        try:
            while chunk := os.read(self.fd, EVENT.size * 64):
                for offset in range(0, len(chunk) - EVENT.size + 1, EVENT.size):
                    _, _, kind, code, value = EVENT.unpack_from(chunk, offset)
                    if kind == EV_KEY and value == 1:
                        codes.append(code)
        except BlockingIOError:
            pass
        return codes

    def close(self) -> None:
        os.close(self.fd)


def _keyboard_seated(players: list[dict]) -> bool:
    return any(p.get("keyboard") is True for p in players)


def _keyboards(players: list[dict]) -> list[str]:
    """The `eventN` nodes danstick says took the keyboard's seat."""
    for player in players:
        if player.get("keyboard") is True:
            return [os.path.basename(str(n)) for n in player.get("keyboards") or [] if n]
    return []


class Seating(Room):
    """A game's room that also notices the keyboard seat starting to fill."""

    def __init__(self, socket_path, sdl):
        super().__init__(socket_path, sdl)
        self.keyboard_filling = False

    def frame(self) -> None:
        for event in self.danstick.poll():
            self.listening.apply(event)
            if event.get("event") == "progress" and event.get("name") == "Keyboard and Mouse":
                self.keyboard_filling = float(event.get("frac") or 0) > 0
        listen = self.listening.wanted()
        if listen is not None:
            self.danstick.send(listen)
        for event in self.sdl.event.get():
            if event.type == self.sdl.JOYDEVICEADDED:
                self.sticks.add(event.device_index)
            elif event.type == self.sdl.JOYDEVICEREMOVED:
                self.sticks.remove(event.instance_id)

    def seat_pad(self, pad: HidPad) -> bool:
        for _ in range(3):
            pad.down(0)
            self.run(PAIR)
            pad.up(0)
            if self.until(lambda p: p.seated(1), seconds=4.0):
                return True
        return False


def test_a_pads_own_keyboard_never_takes_the_keyboard_seat(daemon, sdl):
    with HidKeyboard(KEYBOARD_NAME, UNIQ, ADAPTER) as lizard:
        room = Seating(_socket(daemon), sdl)
        room.run(1.0)
        # Down before its pad exists: danstick reads it as a desk keyboard until then.
        lizard.down(HID_SPACE)
        assert room.until(lambda p: p.keyboard_filling, seconds=1.2), (
            "danstick never read the keyboard before its pad came: the rest proves nothing"
        )
        with HidPad(PAD_NAME, UNIQ, ADAPTER) as pad:
            room.run(PAIR + 2.0)
            lizard.up()
            assert not _keyboard_seated(room.players), (
                f"a space bar on the pad's own keyboard took the keyboard seat: {room.players}"
            )

            assert room.seat_pad(pad), "the pad took no seat"
            for usage in (HID_SPACE, HID_ENTER):
                lizard.down(usage)
                room.run(PAIR + 1.0)
                lizard.up()
                room.run(0.3)
                assert not _keyboard_seated(room.players), (
                    f"the seated pad's keyboard ({usage:#x}) took the keyboard seat: {room.players}"
                )
        room.close()


def test_one_dpad_press_moves_the_picker_once(sdl):
    """No daemon: the picker reads the pad through SDL and holds the pad's keyboard."""
    with HidKeyboard(KEYBOARD_NAME, UNIQ, ADAPTER) as lizard, HidPad(PAD_NAME, UNIQ, ADAPTER) as pad:
        sticks = pads.init()
        hush = Hush()
        hush.refresh()
        moves: list[str] = []

        def frames(seconds: float) -> None:
            end = time.monotonic() + seconds
            while time.monotonic() < end:
                for event in sdl.event.get():
                    if event.type == sdl.JOYDEVICEADDED:
                        sticks.add(event.device_index)
                        hush.refresh()
                    elif (step := pads.direction(event)) and step != (0, 0):
                        moves.append(f"pad {step}")
                time.sleep(0.02)

        frames(1.0)
        node = event_node(KEYBOARD_NAME)
        assert node, "the pad's keyboard has no event node"
        assert os.path.basename(node) in hush.held, f"the pad's keyboard is not held: {sorted(hush.held)}"
        compositor = Compositor(node)
        try:
            # Lizard mode: one d-pad press is the pad's hat and the keyboard's arrow at once.
            pad.point(HAT_RIGHT)
            lizard.down(HID_RIGHT)
            time.sleep(0.05)
            pad.point(HAT_CENTRE)
            lizard.up()
            frames(1.0)
            moves += [f"key {code}" for code in compositor.pressed() if code == KEY_RIGHT]
            assert moves == ["pad (1, 0)"], f"one press moved the picker {moves}"
        finally:
            compositor.close()
            hush.release()
            sticks.close_all()


def test_the_keyboard_seat_names_the_keyboard_that_took_it(daemon, sdl):
    with FakePad("E2E Desk Keyboard", 0x1D6B, 0x0104, 1, phys="usb-desk/input0", keyboard=True,
                 keys=(KEY_SPACE,)) as desk:
        room = Seating(_socket(daemon), sdl)
        room.run(1.0)
        node = event_node("E2E Desk Keyboard")
        assert node, "the desk keyboard has no event node"
        desk.down(KEY_SPACE)
        seated = room.until(lambda p: _keyboard_seated(p.players), seconds=PAIR + 4.0)
        desk.up(KEY_SPACE)
        assert seated, f"a held space bar seated no keyboard: {room.players}"
        assert _keyboards(room.players) == [os.path.basename(node)], room.players
        room.close()
