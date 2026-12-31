"""A controller and its own keyboard, made through /dev/uhid so both carry one Uniq.

uinput cannot set a Uniq, and the Uniq is how a Bluetooth pad's `Keyboard`
collection is known to be the pad's (CLAUDE.md, Gotchas). hid-generic turns
these report descriptors into the same evdev nodes a real one gets.
"""

from __future__ import annotations

import os
import struct
import time

UHID = "/dev/uhid"
UHID_DESTROY, UHID_CREATE2, UHID_INPUT2 = 1, 11, 12
BUS_BLUETOOTH = 0x05

# A gamepad: eight buttons, an X/Y stick and a hat; one 4-byte report.
GAMEPAD = bytes.fromhex(
    "05 01 09 05 a1 01"
    " 05 09 19 01 29 08 15 00 25 01 75 01 95 08 81 02"
    " 05 01 09 30 09 31 15 81 25 7f 75 08 95 02 81 02"
    " 09 39 15 00 25 07 35 00 46 3b 01 65 14 75 04 95 01 81 42"
    " 75 04 95 01 81 03"
    " c0"
)
# A boot keyboard: modifiers, a reserved byte, six keys.
KEYBOARD = bytes.fromhex(
    "05 01 09 06 a1 01"
    " 05 07 19 e0 29 e7 15 00 25 01 75 01 95 08 81 02"
    " 95 01 75 08 81 01"
    " 95 06 75 08 15 00 25 65 05 07 19 00 29 65 81 00"
    " c0"
)

# HID usage ids on the keyboard page.
HID_ENTER, HID_SPACE, HID_RIGHT = 0x28, 0x2C, 0x4F
# Hat positions: 0 is up, clockwise; 8 is outside the range and means centred.
HAT_RIGHT, HAT_CENTRE = 2, 8


def available() -> str:
    """Why a HID device cannot be made here, or "" when one can."""
    if not os.path.exists(UHID):
        return "no /dev/uhid on this machine"
    if not os.access(UHID, os.W_OK):
        return "/dev/uhid is not writable"
    return ""


class FakeHid:
    """One HID device, until it is closed."""

    def __init__(self, name: str, descriptor: bytes, uniq: str, phys: str = "",
                 vendor: int = 0x1209, product: int = 0x0E2E):
        self.name = name
        self._fd = os.open(UHID, os.O_RDWR | os.O_NONBLOCK)
        os.write(self._fd, struct.pack(
            "<I128s64s64sHHIIII4096s", UHID_CREATE2, name.encode(), phys.encode(), uniq.encode(),
            len(descriptor), BUS_BLUETOOTH, vendor, product, 1, 0, descriptor,
        ))
        # udev, then danstick's scan, then SDL.
        time.sleep(0.8)

    def report(self, data: bytes) -> None:
        os.write(self._fd, struct.pack("<IH", UHID_INPUT2, len(data)) + data)
        self._drain()

    def _drain(self) -> None:
        # START/OPEN/CLOSE notices queue up here; a full queue only drops them, but read them anyway.
        try:
            while os.read(self._fd, 8192):
                pass
        except (BlockingIOError, OSError):
            pass

    def close(self) -> None:
        if self._fd >= 0:
            try:
                os.write(self._fd, struct.pack("<I", UHID_DESTROY))
            finally:
                os.close(self._fd)
                self._fd = -1

    def __enter__(self) -> FakeHid:
        return self

    def __exit__(self, *_exc) -> None:
        self.close()


class HidPad(FakeHid):
    """The gamepad half: buttons and a hat."""

    def __init__(self, name: str, uniq: str, phys: str = ""):
        super().__init__(name, GAMEPAD, uniq, phys)
        self.buttons = 0
        self.hat = HAT_CENTRE
        self._send()

    def _send(self) -> None:
        self.report(bytes([self.buttons, 0, 0, self.hat & 0x0F]))

    def down(self, button: int = 0) -> None:
        self.buttons |= 1 << button
        self._send()

    def up(self, button: int = 0) -> None:
        self.buttons &= ~(1 << button)
        self._send()

    def point(self, hat: int) -> None:
        self.hat = hat
        self._send()


class HidKeyboard(FakeHid):
    """The keyboard collection a pad carries beside its joystick."""

    def __init__(self, name: str, uniq: str, phys: str = ""):
        super().__init__(name, KEYBOARD, uniq, phys)

    def down(self, usage: int) -> None:
        self.report(bytes([0, 0, usage, 0, 0, 0, 0, 0]))

    def up(self) -> None:
        self.report(bytes(8))
