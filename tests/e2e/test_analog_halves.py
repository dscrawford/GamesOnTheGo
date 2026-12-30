"""A streamed Xbox Series pad's half-pulled trigger and half-tilted stick reach the game as halves.

Sunshine's pad (libvirtualhid over uinput, 045e:0b13) is mirrored, so its clone
carries the pad's own events; what a game reads is that clone through SDL's
gamepad API, under the mapping `danstick exec` puts in SDL_GAMECONTROLLERCONFIG.
GTA VI over a stream on 2026-12-29 read every trigger and stick as 0% or 100%,
from a pad with a walk stored for it, so both layers are checked with and
without one.
"""

from __future__ import annotations

import fcntl
import json
import os
import struct
import subprocess
import sys

import pytest
from fakepad import ABS_X, ABS_Y, BTN_EAST, BTN_NORTH, BTN_SOUTH, BTN_WEST, FakePad, event_node
from test_controllers import PATIENCE, Picker, _socket

ABS_Z, ABS_RX, ABS_RY, ABS_RZ, ABS_HAT0X, ABS_HAT0Y = 0x02, 0x03, 0x04, 0x05, 0x10, 0x11
NAME = "Sunshine P1 (libvirtualhid) X-Box Series Controller"
TRIGGER_MAX = 255
# libvirtualhid's uinput gamepad (uhid_backend.cpp): its buttons, the sparse
# slots it reserves, KEY_RECORD for Share, and its axes as (min, max, fuzz, flat).
SERIES_BUTTONS = (
    BTN_SOUTH, BTN_EAST, 0x132, BTN_NORTH, BTN_WEST, 0x135, 0x136, 0x137, 0x138, 0x139,
    0x13A, 0x13B, 0x13C, 0x13D, 0x13E, 167,
)
STICK = (-32768, 32767, 16, 128)
SERIES_AXES = {
    ABS_X: STICK, ABS_Y: STICK, ABS_RX: STICK, ABS_RY: STICK,
    ABS_Z: (0, TRIGGER_MAX, 0, 0), ABS_RZ: (0, TRIGGER_MAX, 0, 0),
    ABS_HAT0X: (-1, 1, 0, 0), ABS_HAT0Y: (-1, 1, 0, 0),
}


def _button(index: int) -> dict:
    return {"index": index, "kind": "button", "value": 0}


def _axis(index: int, sign: int) -> dict:
    return {"index": index, "kind": "axis", "value": sign}


def _hat(value: int) -> dict:
    return {"index": 0, "kind": "hat", "value": value}


# The desktop's stored walk: each analog control a half-axis, as a walk records it.
WALK = {
    "a": _button(0), "b": _button(1), "x": _button(3), "y": _button(4),
    "leftshoulder": _button(6), "rightshoulder": _button(7),
    "back": _button(10), "start": _button(11), "guide": _button(12),
    "leftstick": _button(13), "rightstick": _button(14),
    "dpup": _hat(1), "dpright": _hat(2), "dpdown": _hat(4), "dpleft": _hat(8),
    "leftstick_left": _axis(0, -1), "leftstick_right": _axis(0, 1),
    "leftstick_up": _axis(1, -1), "leftstick_down": _axis(1, 1),
    "lefttrigger": _axis(2, 1),
    "rightstick_left": _axis(3, -1), "rightstick_right": _axis(3, 1),
    "rightstick_up": _axis(4, -1), "rightstick_down": _axis(4, 1),
    "righttrigger": _axis(5, 1),
}

# The first gamepad SDL3 lists, as Wine's SDL bus opens it; its axes per stdin line.
PROBE = r"""
import ctypes, json, os, sys, time
sdl = ctypes.CDLL(os.environ["GOTG_E2E_LIBSDL3"])
sdl.SDL_Init.restype = ctypes.c_bool
sdl.SDL_GetGamepads.restype = ctypes.POINTER(ctypes.c_uint32)
sdl.SDL_OpenGamepad.restype = ctypes.c_void_p
sdl.SDL_OpenGamepad.argtypes = [ctypes.c_uint32]
sdl.SDL_GetGamepadName.restype = ctypes.c_char_p
sdl.SDL_GetGamepadName.argtypes = [ctypes.c_void_p]
sdl.SDL_GetGamepadMapping.restype = ctypes.c_char_p
sdl.SDL_GetGamepadMapping.argtypes = [ctypes.c_void_p]
sdl.SDL_GetGamepadAxis.restype = ctypes.c_int16
sdl.SDL_GetGamepadAxis.argtypes = [ctypes.c_void_p, ctypes.c_int]
sdl.SDL_GetError.restype = ctypes.c_char_p
if not sdl.SDL_Init(0x2000):  # SDL_INIT_GAMEPAD
    print(json.dumps({"error": sdl.SDL_GetError().decode()}), flush=True)
    sys.exit(1)
pad = None
end = time.monotonic() + 10
while pad is None and time.monotonic() < end:
    sdl.SDL_PumpEvents()
    count = ctypes.c_int(0)
    ids = sdl.SDL_GetGamepads(ctypes.byref(count))
    if count.value:
        pad = sdl.SDL_OpenGamepad(ids[0])
    time.sleep(0.05)
if not pad:
    print(json.dumps({"error": "no gamepad"}), flush=True)
    sys.exit(1)
name = sdl.SDL_GetGamepadName(pad)
mapping = sdl.SDL_GetGamepadMapping(pad)
print(json.dumps({"ready": True, "name": (name or b"").decode(), "mapping": (mapping or b"").decode()}), flush=True)
# SDL_GamepadAxis.
axes = {"leftx": 0, "lefty": 1, "rightx": 2, "righty": 3, "lefttrigger": 4, "righttrigger": 5}
for _ in sys.stdin:
    sdl.SDL_UpdateGamepads()
    print(json.dumps({name: sdl.SDL_GetGamepadAxis(pad, axis) for name, axis in axes.items()}), flush=True)
"""

LAUNCH = {
    "SDL_VIDEODRIVER": "dummy",
    "SDL_JOYSTICK_HIDAPI": "0",
    "SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS": "1",
}

# EVIOCGABS(abs): _IOR('E', 0x40 + abs, struct input_absinfo).
ABSINFO = struct.Struct("6i")


def _evdev_value(node: str, code: int) -> int:
    fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
    try:
        request = (2 << 30) | (ABSINFO.size << 16) | (ord("E") << 8) | (0x40 + code)
        return ABSINFO.unpack(fcntl.ioctl(fd, request, bytes(ABSINFO.size)))[0]
    finally:
        os.close(fd)


def _store_walk(daemon) -> None:
    """The walk, filed for xboxseries the way the overlay files one (`console:` scope)."""
    signature = f"045e:0b13:{NAME}"
    directory = os.path.join(daemon.env["XDG_DATA_HOME"], "danstick", "devices")
    os.makedirs(directory, exist_ok=True)
    filename = "".join(c if c.isalnum() or c in "._-" else "_" for c in signature)
    while "__" in filename:
        filename = filename.replace("__", "_")
    profile = {
        "signature": signature,
        "name": NAME,
        "mappings": {"console:xboxseries": {"buttons": WALK, "layout": "generic", "name": ""}},
    }
    with open(os.path.join(directory, filename + ".json"), "w") as out:
        json.dump(profile, out)


# Half a trigger, half a stick each way: what each should read, as a fraction of full.
HALF = {ABS_Z: TRIGGER_MAX // 2 + 1, ABS_RZ: TRIGGER_MAX // 2 + 1, ABS_X: 16384, ABS_RY: -16384}
EXPECT = {"lefttrigger": 0.5, "righttrigger": 0.5, "leftx": 0.5, "righty": -0.5}
FULL = {ABS_Z: TRIGGER_MAX, ABS_RZ: TRIGGER_MAX, ABS_X: 32767, ABS_RY: -32768}
REST = {ABS_Z: 0, ABS_RZ: 0, ABS_X: 0, ABS_RY: 0}


@pytest.mark.parametrize("walked", [False, True], ids=["mirrored", "walked"])
def test_a_half_pulled_trigger_and_a_half_tilted_stick_reach_the_game_as_halves(daemon, sdl, walked):
    if not os.path.exists(os.environ.get("GOTG_E2E_LIBSDL3", "")):
        pytest.fail("no SDL3 here (GOTG_E2E_LIBSDL3): run this through `nix run .#test-controllers`")
    if walked:
        _store_walk(daemon)
    with FakePad(NAME, vendor=0x045E, product=0x0B13, version=0x0001, buttons=SERIES_BUTTONS, axes=SERIES_AXES) as pad:
        picker = Picker(_socket(daemon), sdl)
        game = None
        try:
            picker.run(1.0)
            assert picker.claim(pad, 1), "the pad took no seat"
            picker.run(1.0)
            clone = event_node("danstick Player 1")
            assert clone, "danstick seated the pad but published no clone"
            game = subprocess.Popen(
                ["danstick", "exec", "--console", "xboxseries", "--", sys.executable, "-c", PROBE],
                env={**os.environ, **daemon.env, **LAUNCH},
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            hello = json.loads(game.stdout.readline() or "{}")
            assert hello.get("ready"), f"the game found no gamepad: {hello} {game.stderr.read()[-800:]}"

            def hold(values: dict[int, int]) -> tuple[dict, dict]:
                for code, value in values.items():
                    pad.axis(code, value)
                picker.run(0.3)
                game.stdin.write("\n")
                game.stdin.flush()
                read = json.loads(game.stdout.readline())
                return {code: _evdev_value(clone, code) for code in values}, read

            raw, half = hold(HALF)
            _, full = hold(FULL)
            _, rest = hold(REST)
            under = f"half {half}, full {full}, rest {rest} under {hello['mapping']}"

            assert raw == HALF, f"the clone did not carry the pad's values: {raw} for {HALF}"
            for name, fraction in EXPECT.items():
                peak = 32767 if fraction > 0 else 32768
                assert abs(half[name] / peak - fraction) < 0.15, f"{name} at half read {half[name]}: {under}"
                assert abs(full[name]) > 0.9 * peak, f"{name} at full read {full[name]}: {under}"
                assert abs(rest[name]) < 0.05 * peak, f"{name} at rest read {rest[name]}: {under}"
        finally:
            if game is not None and game.poll() is None:
                game.stdin.close()
                try:
                    game.wait(timeout=PATIENCE)
                except subprocess.TimeoutExpired:
                    game.kill()
            picker.close()
