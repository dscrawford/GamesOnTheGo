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

# Opens the first gamepad SDL lists and reports what it reads, until stdin closes.
PROBE = r"""
import json, sys, select, time
import os, subprocess
if len(sys.argv) > 1 and os.environ.get("SDL_GAMECONTROLLERCONFIG"):
    os.environ["SDL_GAMECONTROLLERCONFIG"] = subprocess.run(
        ["sed", "-E", "-f", sys.argv[1]], input=os.environ["SDL_GAMECONTROLLERCONFIG"],
        capture_output=True, text=True, check=True).stdout
import pygame
from pygame._sdl2 import controller
pygame.init()
controller.init()
pad = None
end = time.monotonic() + 10
while pad is None and time.monotonic() < end:
    pygame.event.pump()
    for i in range(controller.get_count()):
        if controller.is_controller(i):
            pad = controller.Controller(i)
            break
    time.sleep(0.05)
if pad is None:
    print(json.dumps({"error": "no gamepad"}), flush=True)
    sys.exit(1)
print(json.dumps({"ready": True, "name": pad.name, "mapping": pad.get_mapping()}), flush=True)
axes = {"leftx": pygame.CONTROLLER_AXIS_LEFTX, "lefty": pygame.CONTROLLER_AXIS_LEFTY,
        "lefttrigger": pygame.CONTROLLER_AXIS_TRIGGERLEFT, "righttrigger": pygame.CONTROLLER_AXIS_TRIGGERRIGHT}
buttons = {"leftshoulder": pygame.CONTROLLER_BUTTON_LEFTSHOULDER,
           "rightshoulder": pygame.CONTROLLER_BUTTON_RIGHTSHOULDER}
peak = {name: 0 for name in axes}
held = {name: False for name in buttons}
while not select.select([sys.stdin], [], [], 0.01)[0]:
    pygame.event.pump()
    for name, axis in axes.items():
        value = pad.get_axis(axis)
        if abs(value) > abs(peak[name]):
            peak[name] = value
    for name, button in buttons.items():
        held[name] = held[name] or bool(pad.get_button(button))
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


# The remap Party Board's launch applies (usa.mario_party_4_rev1.pc.nix), from the tree.
PARTYBOARD_SED = os.path.join(
    os.environ.get("GOTG_DEV_ROOT", os.path.join(os.path.dirname(__file__), "..", "..")),
    "src/client/env/games/gamecube/partyboard-pads.sed",
)


def _play(daemon, sdl, *probe_args: str) -> tuple[dict, dict]:
    """Seat a pad, start the probe as a game under `danstick exec`, move the stick and press LB and RB."""
    with FakePad("E2E Native Pad", vendor=0x2DC8, product=0x3106) as pad:
        picker = Picker(_socket(daemon), sdl)
        try:
            picker.run(1.0)
            assert picker.claim(pad, 1), "the pad took no seat"
            picker.run(1.0)
            game = subprocess.Popen(
                ["danstick", "exec", "--", sys.executable, "-c", PROBE, *probe_args],
                env={**os.environ, **daemon.env, "SDL_VIDEODRIVER": "dummy", "SDL_JOYSTICK_HIDAPI": "0"},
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
