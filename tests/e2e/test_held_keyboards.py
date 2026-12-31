"""The picker holds every controller's keyboard and mouse, and nothing else.

Any pad and any keyboard drive the picker, so a controller that is also a
keyboard -- a Steam Controller in lizard mode, a Bluetooth Xbox pad's extra
collections -- would move it twice per press: once as a pad, once as a key.
`hush.py` grabs those nodes for the picker's lifetime. Pygame under the dummy
driver has no keyboard path, so a second reader on the node stands in for the
compositor.
"""

from __future__ import annotations

import os
import time

from fakepad import KEY_RIGHT, FakePad, event_node

from gotg_ui.hush import Hush, a_controllers, parse


def _reader(path: str):
    """The compositor, as far as a grab is concerned: another fd on the node."""
    return os.open(path, os.O_RDONLY | os.O_NONBLOCK)


def _arrived(fd: int, seconds: float = 0.6) -> bool:
    """Whether any event reaches this fd in this long."""
    end = time.monotonic() + seconds
    while time.monotonic() < end:
        try:
            if os.read(fd, 4096):
                return True
        except BlockingIOError:
            pass
        time.sleep(0.02)
    return False


def test_a_controllers_keyboard_and_mouse_never_reach_the_compositor(sdl):
    """Nothing reaches the compositor from a held node until the picker lets go; a real keyboard is never held."""
    with (
        FakePad("E2E Xbox Pad", phys="usb-e2e/input0") as pad,
        FakePad("E2E Xbox Pad Keyboard", phys="usb-e2e/input0", keyboard=True) as lizard,
        FakePad("E2E Real Keyboard", 0x1D6B, 0x0001, 1, phys="usb-desk/input0", keyboard=True) as real,
    ):
        del pad  # it is there to make the keyboard a controller's; nothing presses it
        time.sleep(0.5)
        lizard_node = event_node("E2E Xbox Pad Keyboard")
        real_node = event_node("E2E Real Keyboard")
        assert lizard_node and real_node, "the kernel never listed the keyboards"

        compositor = _reader(lizard_node)
        desk = _reader(real_node)
        try:
            hush = Hush()
            held = hush.refresh()
            assert os.path.basename(lizard_node) in held, f"the controller's keyboard was not held: {held}"
            assert os.path.basename(real_node) not in held, "a real keyboard was grabbed"

            lizard.tap(KEY_RIGHT)
            assert not _arrived(compositor), "a key from the controller's keyboard reached the compositor"
            real.tap(KEY_RIGHT)
            assert _arrived(desk), "the real keyboard was silenced"

            hush.release()
            lizard.tap(KEY_RIGHT)
            assert _arrived(compositor), "the grab outlived the picker"
        finally:
            os.close(compositor)
            os.close(desk)


# --- the keyboard as a player -------------------------------------------------


def test_a_controllers_keyboard_is_held_and_its_joystick_is_not():
    """The leaking input, named, and the one node that must not be held.

    A Steam Controller in lizard mode types Enter when A is pressed, and the
    launch gate took Enter as "start now" -- so pairing one started the game
    with nobody having held anything. The picker still takes keys, so a
    keyboard that shares a pad's phys is held, and the pad's own joystick node
    is left for SDL to read.
    """
    # A pad and the keyboard that belongs to it, sharing a phys the way an
    # Xbox pad's collections do on a USB port.
    with FakePad("E2E Xbox Pad", phys="e2e-hush/input0"), FakePad(
        "E2E Xbox Pad Keyboard", 0x045E, 0x028E, 2, phys="e2e-hush/input0", keyboard=True
    ):
        time.sleep(0.6)
        with open("/proc/bus/input/devices") as devices:
            text = devices.read()
        wanted = [node.name for node in a_controllers(parse(text))]
        assert any("E2E Xbox Pad Keyboard" in name for name in wanted), (
            f"the rule did not see the pad's keyboard as one: {wanted}"
        )

        hush = Hush()
        held = hush.refresh(text)
        try:
            node = event_node("E2E Xbox Pad Keyboard")
            assert node, "the fake keyboard has no event node to hold"
            assert node.rsplit("/", 1)[-1] in held, (
                f"hush did not hold {node}; it could still type into the picker"
            )
            # And the pad itself is untouched: grabbing it would take the
            # presses away from SDL, which is how the pad drives the picker.
            joystick = event_node("E2E Xbox Pad")
            assert joystick and joystick.rsplit("/", 1)[-1] not in held
        finally:
            hush.release()
