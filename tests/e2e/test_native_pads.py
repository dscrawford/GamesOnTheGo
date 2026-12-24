"""What a native port reads from danstick's 360 clones, through SDL's gamepad API.

The decompiled ports (Party Board, the recomps) ask for `xbox360` clones and
read them as gamepads, under the mapping `danstick exec` puts in
SDL_GAMECONTROLLERCONFIG. The clone's raw events are tested elsewhere; this is
the layer above them, where Party Board's left stick went dead on every pad.
"""

from __future__ import annotations

import json
import os
import subprocess
import sys
import time

import pytest
from fakepad import ABS_X, ABS_Y, BTN_TL, BTN_TR, FakePad
from test_controllers import PATIENCE, Picker, _socket

# Opens the first gamepad SDL3 lists, as aurora does, and reports what it reads until stdin closes.
PROBE = r"""
import ctypes, json, os, select, subprocess, sys, time
if len(sys.argv) > 1 and os.environ.get("SDL_GAMECONTROLLERCONFIG"):
    os.environ["SDL_GAMECONTROLLERCONFIG"] = subprocess.run(
        ["sed", "-E", "-f", sys.argv[1]], input=os.environ["SDL_GAMECONTROLLERCONFIG"],
        capture_output=True, text=True, check=True).stdout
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
sdl.SDL_GetGamepadButton.restype = ctypes.c_bool
sdl.SDL_GetGamepadButton.argtypes = [ctypes.c_void_p, ctypes.c_int]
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
# SDL_GamepadAxis and SDL_GamepadButton.
axes = {"leftx": 0, "lefty": 1, "lefttrigger": 4, "righttrigger": 5}
buttons = {"leftshoulder": 9, "rightshoulder": 10}
peak = {name: 0 for name in axes}
held = {name: False for name in buttons}
while not select.select([sys.stdin], [], [], 0.01)[0]:
    sdl.SDL_UpdateGamepads()
    for name, axis in axes.items():
        value = sdl.SDL_GetGamepadAxis(pad, axis)
        if abs(value) > abs(peak[name]):
            peak[name] = value
    for name, button in buttons.items():
        held[name] = held[name] or bool(sdl.SDL_GetGamepadButton(pad, button))
print(json.dumps({"peak": peak, "held": held}), flush=True)
"""


@pytest.fixture(params=["seated", "fixed"])
def daemon360(daemon, request):
    """The fixture's daemon, replaced by one publishing 360 clones as a native port's launch asks.

    Fixed slots are what `gotg play` asks for (danstick.sh); seated clones are what a bare daemon makes.
    """
    extra = {"DANSTICK_PAD_IDENTITY": "xbox360"}
    if request.param == "fixed":
        extra["DANSTICK_SLOTS"] = "fixed"
    env = {**os.environ, **daemon.env, **extra}
    started = subprocess.run(["danstick", "ensure-daemon"], env=env, capture_output=True, text=True, timeout=60)
    assert started.returncode == 0, started.stderr[-400:]
    end = time.monotonic() + PATIENCE
    while not os.path.exists(daemon.path) and time.monotonic() < end:
        time.sleep(0.1)
    daemon.env = {**daemon.env, **extra}
    return daemon


# What danstick.sh exports for a launch (danstick_clear_steam_env), plus a headless video driver.
LAUNCH = {
    "SDL_VIDEODRIVER": "dummy",
    "SDL_JOYSTICK_HIDAPI": "0",
    "SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS": "1",
    "SDL_GAMECONTROLLER_IGNORE_DEVICES_EXCEPT": "0x045e/0x028e",
}

# The remap Party Board's launch applies (usa.mario_party_4_rev1.pc.nix), from the tree.
PARTYBOARD_SED = os.path.join(
    os.environ.get("GOTG_DEV_ROOT", os.path.join(os.path.dirname(__file__), "..", "..")),
    "src/client/env/emulators/partyboard-pads.sed",
)


def _play(daemon, sdl, *probe_args: str) -> tuple[dict, dict]:
    """Seat a pad, start the probe as a game under `danstick exec`, move the stick and press LB and RB."""
    if not os.path.exists(os.environ.get("GOTG_E2E_LIBSDL3", "")):
        pytest.fail("no SDL3 here (GOTG_E2E_LIBSDL3): run this through `nix run .#test-controllers`")
    with FakePad("E2E Native Pad", vendor=0x2DC8, product=0x3106) as pad:
        picker = Picker(_socket(daemon), sdl)
        try:
            picker.run(1.0)
            assert picker.claim(pad, 1), "the pad took no seat"
            picker.run(1.0)
            game = subprocess.Popen(
                ["danstick", "exec", "--", sys.executable, "-c", PROBE, *probe_args],
                env={**os.environ, **daemon.env, **LAUNCH},
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            hello = json.loads(game.stdout.readline() or "{}")
            assert hello.get("ready"), f"the game found no gamepad: {hello} {game.stderr.read()[-800:]}"
            end = time.monotonic() + 2.0
            while time.monotonic() < end:
                for code, value in ((ABS_X, 30000), (ABS_Y, -30000)):
                    pad.axis(code, value)
                pad.down(BTN_TL)
                pad.down(BTN_TR)
                picker.run(0.1)
                for code in (ABS_X, ABS_Y):
                    pad.axis(code, 0)
                pad.up(BTN_TL)
                pad.up(BTN_TR)
                picker.run(0.1)
            out, _ = game.communicate("\n", timeout=PATIENCE)
            return hello, json.loads(out.strip().splitlines()[-1])
        finally:
            picker.close()


def test_a_native_port_reads_the_360_clone_s_left_stick(daemon360, sdl):
    hello, seen = _play(daemon360, sdl)
    under = f"{seen} under {hello['mapping']}"
    assert hello["name"] == "danstick Player 1", f"SDL did not take danstick's mapping: {hello}"
    assert abs(seen["peak"]["leftx"]) > 16000, f"left stick X never moved: {under}"
    assert abs(seen["peak"]["lefty"]) > 16000, f"left stick Y never moved: {under}"
    assert all(seen["held"].values()), f"a shoulder never pressed: {under}"


def test_party_board_reads_gamecube_l_and_r_off_the_shoulders(daemon360, sdl):
    """The GameCube walk puts L and R on LB and RB; aurora reads L and R off the triggers."""
    hello, seen = _play(daemon360, sdl, PARTYBOARD_SED)
    under = f"{seen} under {hello['mapping']}"
    assert seen["peak"]["lefttrigger"] > 30000, f"L (LB) is not aurora's L: {under}"
    assert seen["peak"]["righttrigger"] > 30000, f"R (RB) is not aurora's R: {under}"
    assert not any(seen["held"].values()), f"LB or RB still reads as a shoulder (RB is aurora's Z): {under}"
    assert abs(seen["peak"]["leftx"]) > 16000, f"left stick X never moved: {under}"
