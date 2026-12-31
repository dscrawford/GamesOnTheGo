"""A controller that is not there, made out of /dev/uinput.

The QA harness has one of these already (src/client/qa/pad.py), built on
python-evdev because the image it runs in has it. This one is ctypes and the
raw ioctls instead, so the controller tests need nothing but a kernel: they
have to run in a dev shell, on a Steam Deck over ssh, and anywhere somebody is
trying to work out why their pad does nothing.

The identity matters more than it looks. A pad wearing Microsoft's 045e:028e
is the case that broke the picker: danstick's clone mirrors its source's vendor
and product, so SDL finds that pair in its own database and calls *both* of
them "Xbox 360 Controller". Any test that only ever makes up its own ids would
have passed through the whole bug.
"""

from __future__ import annotations

import fcntl
import os
import select
import struct
import threading
import time

EV_SYN, EV_KEY, EV_ABS = 0x00, 0x01, 0x03
EV_FF, EV_UINPUT, FF_RUMBLE = 0x15, 0x0101, 0x50
SYN_REPORT = 0

# The face buttons, by the kernel's names. danstick counts anything at or above
# BTN_FIRST (0x100) as a button somebody could claim a seat with.
BTN_SOUTH, BTN_EAST, BTN_NORTH, BTN_WEST = 0x130, 0x131, 0x133, 0x134
BTN_TL, BTN_TR, BTN_SELECT, BTN_START = 0x136, 0x137, 0x13A, 0x13B
ABS_X, ABS_Y = 0x00, 0x01

UINPUT = "/dev/uinput"


def _iow(nr: int, size: int) -> int:
    """_IOW('U', nr, size), which is how uinput's ioctls are numbered."""
    return (1 << 30) | (size << 16) | (0x55 << 8) | nr


UI_DEV_CREATE = (0x55 << 8) | 1
UI_DEV_DESTROY = (0x55 << 8) | 2
UI_DEV_SETUP = _iow(3, 92)      # struct uinput_setup
UI_ABS_SETUP = _iow(4, 28)      # struct uinput_abs_setup
UI_SET_EVBIT = _iow(100, 4)
UI_SET_KEYBIT = _iow(101, 4)
UI_SET_RELBIT = _iow(102, 4)
UI_SET_ABSBIT = _iow(103, 4)
UI_SET_PHYS = _iow(108, 8)   # _IOW('U', 108, char*): sized as the pointer, which is the argument
UI_SET_FFBIT = _iow(107, 4)
# A rumbling pad's driver side: the kernel hands each upload and erase to whoever
# made the device, and the caller waits until it is answered.
UI_FF_UPLOAD, UI_FF_ERASE = 1, 2
FF_UPLOAD = struct.Struct("Ii48s48s")   # struct uinput_ff_upload: request, retval, effect, old
FF_ERASE = struct.Struct("IiI")         # struct uinput_ff_erase: request, retval, effect id
UI_BEGIN_FF_UPLOAD = (3 << 30) | (FF_UPLOAD.size << 16) | (0x55 << 8) | 200
UI_END_FF_UPLOAD = _iow(201, FF_UPLOAD.size)
UI_BEGIN_FF_ERASE = (3 << 30) | (FF_ERASE.size << 16) | (0x55 << 8) | 202
UI_END_FF_ERASE = _iow(203, FF_ERASE.size)
# struct ff_effect: type, id, direction, trigger, replay, then the union, which
# holds a pointer and so starts at 16; a rumble is its strong and weak magnitudes.
FF_EFFECT = struct.Struct("HhHHHHH2xHH28x")
EVIOCSFF = (1 << 30) | (FF_EFFECT.size << 16) | (0x45 << 8) | 0x80
INPUT_EVENT = struct.Struct("llHHi")

KEY_ENTER, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, KEY_SPACE = 28, 103, 108, 105, 106, 57
REL_X, REL_Y = 0x00, 0x01

# What danstick and SDL both look for before calling something a joypad: buttons
# in the gamepad range, and a pair of absolute axes.
BUTTONS = (BTN_SOUTH, BTN_EAST, BTN_NORTH, BTN_WEST, BTN_TL, BTN_TR, BTN_SELECT, BTN_START)
STICK = (-32768, 32767, 0, 0)


def available() -> str:
    """Why a pad cannot be made here, or "" when one can."""
    if not os.path.exists(UINPUT):
        return "no /dev/uinput on this machine"
    if not os.access(UINPUT, os.W_OK):
        return "/dev/uinput is not writable -- the uinput group, or a udev rule"
    return ""


class FakePad:
    """One controller, until it is closed."""

    def __init__(
        self,
        name: str,
        vendor: int = 0x045E,
        product: int = 0x028E,
        version: int = 0x0110,
        phys: str = "",
        keyboard: bool = False,
        buttons: tuple[int, ...] = (),
        axes: dict[int, tuple[int, int, int, int]] | None = None,
        keys: tuple[int, ...] = (),
        rumble: bool = False,
        rumble_takes: float = 0.0,
    ):
        """A joypad, or with `keyboard` a keyboard-and-mouse that says it is
        one -- the shape a Steam Controller's lizard mode and a Bluetooth
        Xbox pad's extra collections take. `phys` is what ties the two
        together in /proc/bus/input/devices, as the radio address does for
        the real thing. `buttons` and `axes` (code -> min, max, fuzz, flat)
        replace the plain pad's, to wear another pad's shape; `keys` adds to
        the keyboard's (a space bar, for one that asks for a seat). `rumble`
        gives it motors, with a driver that takes `rumble_takes` seconds over
        each effect it is given; `rumbles` counts them."""
        self.name = name
        self.rumbles = 0
        self._driver: threading.Thread | None = None
        self._fd: int = os.open(UINPUT, (os.O_RDWR if rumble else os.O_WRONLY) | os.O_NONBLOCK)
        if rumble and not keyboard:
            fcntl.ioctl(self._fd, UI_SET_EVBIT, EV_FF)
            fcntl.ioctl(self._fd, UI_SET_FFBIT, FF_RUMBLE)
        if keyboard:
            for bit in (EV_KEY, 0x02):          # EV_REL
                fcntl.ioctl(self._fd, UI_SET_EVBIT, bit)
            for key in (KEY_ENTER, KEY_UP, KEY_DOWN, KEY_LEFT, KEY_RIGHT, 0x110, *keys):  # + BTN_LEFT
                fcntl.ioctl(self._fd, UI_SET_KEYBIT, key)
            for axis in (REL_X, REL_Y):
                fcntl.ioctl(self._fd, UI_SET_RELBIT, axis)
        else:
            for bit in (EV_KEY, EV_ABS):
                fcntl.ioctl(self._fd, UI_SET_EVBIT, bit)
            for button in buttons or BUTTONS:
                fcntl.ioctl(self._fd, UI_SET_KEYBIT, button)
            for axis, (low, high, fuzz, flat) in (axes or {ABS_X: STICK, ABS_Y: STICK}).items():
                fcntl.ioctl(self._fd, UI_SET_ABSBIT, axis)
                # struct uinput_abs_setup: __u16 code, then input_absinfo's six ints
                fcntl.ioctl(
                    self._fd,
                    UI_ABS_SETUP,
                    struct.pack("HHiiiiii", axis, 0, 0, low, high, fuzz, flat, 0),
                )
        # struct uinput_setup: input_id (bus, vendor, product, version), name, ff
        fcntl.ioctl(
            self._fd,
            UI_DEV_SETUP,
            struct.pack("HHHH80sI", 3, vendor, product, version, name.encode(), 16 if rumble else 0),
        )
        if phys:
            fcntl.ioctl(self._fd, UI_SET_PHYS, phys.encode() + b"\0")
        fcntl.ioctl(self._fd, UI_DEV_CREATE)
        if rumble:
            self._driver = threading.Thread(target=self._drive, args=(rumble_takes,), daemon=True)
            self._driver.start()
        # udev has to see it, danstick has to scan for it, and SDL has to be told
        # about it. A tenth of a second is not enough on a loaded machine.
        time.sleep(0.5)

    def _drive(self, takes: float) -> None:
        """Answer every effect upload and erase, as the pad's driver would."""
        while (fd := self._fd) >= 0:
            if not select.select([fd], [], [], 0.05)[0]:
                continue
            try:
                data = os.read(fd, INPUT_EVENT.size * 64)
            except OSError:
                continue
            for at in range(0, len(data) - INPUT_EVENT.size + 1, INPUT_EVENT.size):
                _, _, kind, code, request = INPUT_EVENT.unpack_from(data, at)
                if kind != EV_UINPUT:
                    continue
                begin, end, shape = (
                    (UI_BEGIN_FF_UPLOAD, UI_END_FF_UPLOAD, FF_UPLOAD)
                    if code == UI_FF_UPLOAD
                    else (UI_BEGIN_FF_ERASE, UI_END_FF_ERASE, FF_ERASE)
                )
                answer = bytearray(shape.size)
                struct.pack_into("I", answer, 0, request)
                try:
                    fcntl.ioctl(fd, begin, answer)
                    if code == UI_FF_UPLOAD:
                        time.sleep(takes)
                        self.rumbles += 1
                    struct.pack_into("i", answer, 4, 0)
                    fcntl.ioctl(fd, end, answer)
                except OSError:
                    continue

    def _write(self, kind: int, code: int, value: int) -> None:
        os.write(self._fd, struct.pack("llHHi", 0, 0, kind, code, value))
        os.write(self._fd, struct.pack("llHHi", 0, 0, EV_SYN, SYN_REPORT, 0))

    def axis(self, code: int, value: int) -> None:
        """One absolute axis, moved. The stick, for the tests that time it."""
        self._write(EV_ABS, code, value)

    def down(self, button: int = BTN_SOUTH) -> None:
        self._write(EV_KEY, button, 1)

    def up(self, button: int = BTN_SOUTH) -> None:
        self._write(EV_KEY, button, 0)

    def tap(self, button: int = BTN_SOUTH, hold: float = 0.05) -> None:
        self.down(button)
        time.sleep(hold)
        self.up(button)

    def hold(self, button: int = BTN_SOUTH, seconds: float = 0.6) -> None:
        """Long enough to claim a seat. danstick's HOLD_SECONDS is 0.25."""
        self.down(button)
        time.sleep(seconds)
        self.up(button)

    def close(self) -> None:
        if self._fd >= 0:
            fd, self._fd = self._fd, -1
            if self._driver:
                self._driver.join(1.0)
            try:
                fcntl.ioctl(fd, UI_DEV_DESTROY)
            finally:
                os.close(fd)

    def __enter__(self) -> FakePad:
        return self

    def __exit__(self, *_exc) -> None:
        self.close()


class Rumble:
    """A game's rumble effect on a pad's node: made, played, and changed at will."""

    def __init__(self, node: str):
        self._fd = os.open(node, os.O_RDWR)
        self._id = -1
        self.level(1)
        os.write(self._fd, INPUT_EVENT.pack(0, 0, EV_FF, self._id, 1))

    def level(self, strong: int) -> None:
        """Make the effect, or change the one made; waits on whoever drives the node."""
        effect = bytearray(FF_EFFECT.pack(FF_RUMBLE, self._id, 0, 0, 0, 0, 0, strong, strong))
        fcntl.ioctl(self._fd, EVIOCSFF, effect)
        self._id = struct.unpack_from("h", effect, 2)[0]

    def close(self) -> None:
        os.close(self._fd)


def event_node(name: str) -> str | None:
    """The /dev/input/eventN behind a device name, or None."""
    block_name, handlers = None, ""
    with open("/proc/bus/input/devices") as devices:
        for line in devices:
            if line.startswith('N: Name="'):
                block_name = line.split('"')[1]
            elif line.startswith("H: Handlers=") and block_name == name:
                handlers = line.split("=", 1)[1]
                for handler in handlers.split():
                    if handler.startswith("event"):
                        return f"/dev/input/{handler}"
    return None


def kernel_names() -> list[str]:
    """Every input device the kernel has, by name. For seeing a clone appear."""
    out = []
    with open("/proc/bus/input/devices") as devices:
        for line in devices:
            if line.startswith('N: Name="'):
                out.append(line.split('"')[1])
    return out
