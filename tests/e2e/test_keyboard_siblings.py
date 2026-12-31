"""A seated controller's own keyboard is never the keyboard seat, and one press is one move.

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
from fakepad import KEY_ENTER, KEY_RIGHT, KEY_SPACE, FakePad, event_node
from test_controllers import PAIR, Picker, _socket

from gotg_ui import keys as keys_rule
from gotg_ui import pads
from gotg_ui.intents import keyboard_heard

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


class Counting(Picker):
    """The picker's loop, counting what would move the selection: pad steps,
    and keys the compositor delivers that the keyboard rule lets through."""

    def __init__(self, socket_path, sdl):
        super().__init__(socket_path, sdl)
        self.moves: list[str] = []
        self.compositor: Compositor | None = None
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
                continue
            if event.type == self.sdl.JOYDEVICEREMOVED:
                self.sticks.remove(event.instance_id)
                continue
            step = pads.direction(event)
            if step and step != (0, 0):
                self.moves.append(f"pad {step}")
        if self.compositor is not None:
            arrows = {KEY_RIGHT: self.sdl.K_RIGHT, KEY_ENTER: self.sdl.K_RETURN, KEY_SPACE: self.sdl.K_SPACE}
            for code in self.compositor.pressed():
                key = arrows.get(code)
                heard = keys_rule.heard(self.players, self.danstick.connected)
                if key == self.sdl.K_RIGHT and keyboard_heard(key, heard):
                    self.moves.append("key right")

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
        picker = Counting(_socket(daemon), sdl)
        picker.run(1.0)
        # Down before its pad exists: danstick reads it as a desk keyboard until then.
        lizard.down(HID_SPACE)
        assert picker.until(lambda p: p.keyboard_filling, seconds=1.2), (
            "danstick never read the keyboard before its pad came: the rest proves nothing"
        )
        with HidPad(PAD_NAME, UNIQ, ADAPTER) as pad:
            picker.run(PAIR + 2.0)
            lizard.up()
            assert not keys_rule.seated(picker.players), (
                f"a space bar on the pad's own keyboard took the keyboard seat: {picker.players}"
            )

            assert picker.seat_pad(pad), "the pad took no seat"
            for usage in (HID_SPACE, HID_ENTER):
                lizard.down(usage)
                picker.run(PAIR + 1.0)
                lizard.up()
                picker.run(0.3)
                assert not keys_rule.seated(picker.players), (
                    f"the seated pad's keyboard ({usage:#x}) took the keyboard seat: {picker.players}"
                )
        picker.close()


def test_one_dpad_press_moves_the_picker_once(daemon, sdl):
    with HidKeyboard(KEYBOARD_NAME, UNIQ, ADAPTER) as lizard, HidPad(PAD_NAME, UNIQ, ADAPTER) as pad:
        picker = Counting(_socket(daemon), sdl)
        picker.run(1.0)
        assert picker.seat_pad(pad), "the pad took no seat"
        # A keyboard seat, so a stray arrow would be heard: the case that moved twice.
        picker.danstick.seat_keyboard()
        assert picker.until(lambda p: keys_rule.seated(p.players), seconds=6.0), picker.players
        picker.run(1.0)

        node = event_node(KEYBOARD_NAME)
        assert node, "the pad's keyboard has no event node"
        picker.compositor = Compositor(node)
        try:
            picker.moves.clear()
            # Lizard mode: one d-pad press is the pad's hat and the keyboard's arrow at once.
            pad.point(HAT_RIGHT)
            lizard.down(HID_RIGHT)
            time.sleep(0.05)
            pad.point(HAT_CENTRE)
            lizard.up()
            picker.run(1.0)
            assert picker.moves == ["pad (1, 0)"], f"one press moved the picker {picker.moves}"
        finally:
            picker.compositor.close()
        picker.close()


def test_the_keyboard_seat_names_the_keyboard_that_took_it(daemon, sdl):
    with FakePad("E2E Desk Keyboard", 0x1D6B, 0x0104, 1, phys="usb-desk/input0", keyboard=True,
                 keys=(KEY_SPACE,)) as desk:
        picker = Counting(_socket(daemon), sdl)
        picker.run(1.0)
        node = event_node("E2E Desk Keyboard")
        assert node, "the desk keyboard has no event node"
        desk.down(KEY_SPACE)
        seated = picker.until(lambda p: keys_rule.seated(p.players), seconds=PAIR + 4.0)
        desk.up(KEY_SPACE)
        assert seated, f"a held space bar seated no keyboard: {picker.players}"
        assert keys_rule.keyboards(picker.players) == [os.path.basename(node)], picker.players
        picker.close()
