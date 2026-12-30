"""The picker started by Steam keeps Steam's ignore list.

Steam hands everything it launches SDL_GAMECONTROLLER_IGNORE_DEVICES naming
the pads Steam Input mirrors as its virtual gamepad. The picker reads every
pad SDL lists, so a pad on that list heard raw as well would step twice for
one press. The games take the list back out (danstick_clear_steam_env), since
danstick's clones wear the same ids; the picker no longer hears danstick and
leaves it.

Each case is a subprocess, because SDL reads the hint once, when its
controller subsystem starts: the picker's own Python, pygame's SDL 2, with the
environment Steam gives it.
"""

from __future__ import annotations

import os
import subprocess
import sys

import fakepad
import pytest
from fakepad import FakePad

# From the Deck's picker, verbatim but for the ~700 pairs between these.
STEAM_IGNORES = ",".join(
    [
        "0x2808/0x1015",
        "0x28de/0x1002",
        "0x28de/0x1205",
        "0x28de/0x1302",
        "0x28de/0x1303",
        "0x28de/0x1304",
        "0x28de/0x1305",
        "0x045e/0x028e",
        "0x045e/0x028f",
        "0x057e/0x2009",
        "0x054c/0x0ce6",
    ]
)

# A Steam Controller puck's ids, and the commonest pad of all, an Xbox 360 pad's.
PADS = {
    "steam-controller": (0x28DE, 0x1304, 0x0001),
    "xbox-360": (0x045E, 0x028E, 0x0110),
}

PROBE = """
import sys, time
if sys.argv[1] == "picker":
    import gotg_ui  # noqa: F401 -- what the picker's environment is, before SDL
import pygame
pygame.init()
pygame.joystick.init()
want = sys.argv[2]
seen = []
end = time.monotonic() + 3.0
while time.monotonic() < end:
    pygame.event.pump()
    seen = [pygame.joystick.Joystick(i).get_guid() for i in range(pygame.joystick.get_count())]
    if any(want in guid for guid in seen):
        break
    time.sleep(0.1)
print(" ".join(seen))
"""


def _guid_part(vendor: int, product: int) -> str:
    """How a vendor/product pair reads inside an SDL GUID: little-endian
    words, vendor at bytes 4-5 and product at 8-9."""
    return f"{vendor & 0xFF:02x}{vendor >> 8:02x}0000{product & 0xFF:02x}{product >> 8:02x}"


def _sdl_sees(how: str, want: str) -> list[str]:
    env = {
        **os.environ,
        "SDL_VIDEODRIVER": "dummy",
        "PYGAME_HIDE_SUPPORT_PROMPT": "1",
        "SDL_GAMECONTROLLER_IGNORE_DEVICES": STEAM_IGNORES,
        "SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD": "1",
        # As the picker sets it: HIDAPI off, so the evdev node of a Valve pad is SDL's to list at all.
        "SDL_JOYSTICK_HIDAPI": "0",
    }
    done = subprocess.run(
        [sys.executable, "-c", PROBE, how, want], env=env, capture_output=True, text=True, timeout=30
    )
    assert done.returncode == 0, done.stderr
    return done.stdout.split()


@pytest.mark.parametrize("kind", sorted(PADS))
def test_the_picker_started_by_steam_does_not_hear_a_pad_steam_mirrors(kind):
    trouble = fakepad.available()
    if trouble:
        if os.environ.get("GOTG_E2E_REQUIRE") == "1":
            pytest.fail(f"controller e2e cannot run here, and GOTG_E2E_REQUIRE=1: {trouble}")
        pytest.skip(trouble)
    pytest.importorskip("pygame", reason="run this through `nix run .#test-controllers`")

    vendor, product, version = PADS[kind]
    want = _guid_part(vendor, product)
    with FakePad("E2E Steam Mirrored Pad", vendor=vendor, product=product, version=version):
        picker = _sdl_sees("picker", want)
        assert not any(want in guid for guid in picker), (
            f"the picker, started as Steam starts it, hears a pad Steam Input already mirrors: {picker}"
        )
