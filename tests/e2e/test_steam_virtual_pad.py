"""A game under `danstick exec` opens danstick's clones, never Steam Input's pad or a hidraw.

GTA VI on Darner, launched from Steam (2026-12-30), read one Steam Controller as
two pads with two layouts: Steam Input's `Microsoft X-Box 360 pad 0`
(28de:11ff) and danstick's clone. Proton's umu runs the game in
pressure-vessel's own bwrap, inside exec's, binding /dev again; the probe here
does the same (`--dev-bind /dev /dev`), so whatever exec masks has to survive it.
"""

from __future__ import annotations

import json
import os
import stat
import struct
import subprocess
import sys
import time

import pytest
from fakepad import FakePad
from test_controllers import PATIENCE, Picker, _socket

# What a game can open: every event node with its ids, every hidraw.
OPENS = r"""
import glob, json, os
def ids(node):
    base = f"/sys/class/input/{os.path.basename(node)}/device"
    try:
        read = lambda f: open(f"{base}/{f}").read().strip()
        return read("name"), f"{read('id/vendor')}:{read('id/product')}"
    except OSError:
        return "", ""
def opens(node):
    try:
        os.close(os.open(node, os.O_RDONLY | os.O_NONBLOCK))
        return True
    except OSError:
        return False
events = [
    {"node": n, "name": ids(n)[0], "id": ids(n)[1], "opens": opens(n)}
    for n in sorted(glob.glob("/dev/input/event*"))
]
hidraw = [{"node": n, "opens": opens(n)} for n in sorted(glob.glob("/dev/hidraw*"))]
print(json.dumps({"events": events, "hidraw": hidraw}))
"""

# The joysticks SDL3 lists, by vendor:product.
SDL_LISTS = r"""
import ctypes, json, os, time
sdl = ctypes.CDLL(os.environ["GOTG_E2E_LIBSDL3"])
sdl.SDL_Init.restype = ctypes.c_bool
sdl.SDL_GetJoysticks.restype = ctypes.POINTER(ctypes.c_uint32)
sdl.SDL_GetJoystickNameForID.restype = ctypes.c_char_p
for f in ("SDL_GetJoystickVendorForID", "SDL_GetJoystickProductForID"):
    getattr(sdl, f).restype = ctypes.c_uint16
sdl.SDL_Init(0x200 | 0x2000)
end = time.monotonic() + 2
while time.monotonic() < end:
    sdl.SDL_PumpEvents()
    time.sleep(0.05)
count = ctypes.c_int(0)
ids = sdl.SDL_GetJoysticks(ctypes.byref(count))
seen = [f"{sdl.SDL_GetJoystickVendorForID(ids[i]):04x}:{sdl.SDL_GetJoystickProductForID(ids[i]):04x}"
        for i in range(count.value)]
print(json.dumps(seen))
"""

# What danstick_clear_steam_env exports for a launch, headless.
LAUNCH = {
    "SDL_VIDEODRIVER": "dummy",
    "SDL_JOYSTICK_HIDAPI": "0",
    "SDL_JOYSTICK_ALLOW_BACKGROUND_EVENTS": "1",
}
# What Steam adds to anything it starts.
STEAM = {"SDL_GAMECONTROLLER_ALLOW_STEAM_VIRTUAL_GAMEPAD": "1", "SteamVirtualGamepadInfo": "/dev/null"}
# What danstick_game_env leaves in its place once clones are published.
GOTG = {"SDL_GAMECONTROLLER_IGNORE_DEVICES": "0x28de/0x11ff", "PROTON_DISABLE_HIDRAW": "1"}

# struct uhid_event with a UHID_CREATE2 request; an 8-button HID gamepad, ids no
# kernel driver claims, so hid-generic gives it a hidraw node.
UHID_CREATE2 = 11
GAMEPAD = bytes.fromhex("05 01 09 05 a1 01 05 09 19 01 29 08 15 00 25 01 75 01 95 08 81 02 c0")


class UhidPad:
    """A hidraw gamepad, until closed, made out of /dev/uhid."""

    def __init__(self, name: str):
        self._fd = os.open("/dev/uhid", os.O_RDWR)
        os.write(
            self._fd,
            struct.pack(
                "<I128s64s64sHHIIII4096s",
                UHID_CREATE2,
                name.encode(),
                b"",
                b"",
                len(GAMEPAD),
                3,
                0x1234,
                0x5678,
                1,
                0,
                GAMEPAD,
            ),
        )
        self._made = False
        entry = ""
        end = time.monotonic() + 5
        while not entry and time.monotonic() < end:
            for candidate in sorted(os.listdir("/sys/class/hidraw")):
                with open(f"/sys/class/hidraw/{candidate}/device/uevent") as uevent:
                    if f"HID_NAME={name}" in uevent.read():
                        entry = candidate
            time.sleep(0.1)
        if not entry:
            pytest.fail(f"uhid made no hidraw for {name}")
        self.node = f"/dev/{entry}"
        # A pod's /dev is a copy taken at its start, not the host's devtmpfs: a
        # node made since never appears there, so make it as udev would.
        end = time.monotonic() + 2
        while not os.path.exists(self.node) and time.monotonic() < end:
            time.sleep(0.1)
        if not os.path.exists(self.node):
            with open(f"/sys/class/hidraw/{entry}/dev") as dev:
                major, minor = (int(n) for n in dev.read().split(":"))
            os.mknod(self.node, 0o600 | stat.S_IFCHR, os.makedev(major, minor))
            self._made = True

    def close(self) -> None:
        os.close(self._fd)
        if self._made:
            os.unlink(self.node)


def _uhid() -> bool:
    return os.access("/dev/uhid", os.W_OK)


@pytest.fixture
def fixed(daemon):
    """The fixture's daemon as `gotg play` asks for it: 360 clones in fixed slots."""
    extra = {"DANSTICK_PAD_IDENTITY": "xbox360", "DANSTICK_SLOTS": "fixed"}
    env = {**os.environ, **daemon.env, **extra}
    started = subprocess.run(["danstick", "ensure-daemon"], env=env, capture_output=True, text=True, timeout=60)
    assert started.returncode == 0, started.stderr[-400:]
    end = time.monotonic() + PATIENCE
    while not os.path.exists(daemon.path) and time.monotonic() < end:
        time.sleep(0.1)
    daemon.env = {**daemon.env, **extra}
    return daemon


def _game(daemon, probe: str, env: dict, nested: bool = True) -> object:
    """<probe> run as a game: under `danstick exec` and, as umu does, a bwrap of its own."""
    inner = [sys.executable, "-c", probe]
    if nested:
        inner = ["bwrap", "--dev-bind", "/", "/", "--dev-bind", "/dev", "/dev", "--", *inner]
    done = subprocess.run(
        ["danstick", "exec", "--", *inner],
        env={**os.environ, **daemon.env, **LAUNCH, **env},
        capture_output=True,
        text=True,
        timeout=60,
    )
    assert done.returncode == 0, done.stderr[-800:]
    return json.loads(done.stdout.strip().splitlines()[-1])


def _seated(daemon, sdl, pad) -> Picker:
    picker = Picker(_socket(daemon), sdl)
    picker.run(1.0)
    assert picker.claim(pad, 1), "the pad took no seat"
    picker.run(1.0)
    return picker


def test_a_game_opens_the_clones_and_not_steam_s_pad_or_a_hidraw(fixed, sdl):
    hid = UhidPad("E2E Steam Controller Puck") if _uhid() else None
    try:
        with (
            FakePad("Microsoft X-Box 360 pad 0", vendor=0x28DE, product=0x11FF, version=0x0001),
            FakePad("E2E Steam Pad", vendor=0x2DC8, product=0x3106) as pad,
        ):
            picker = _seated(fixed, sdl, pad)
            try:
                seen = _game(fixed, OPENS, STEAM)
            finally:
                picker.close()
    finally:
        if hid:
            hid.close()
    opened = {e["id"] for e in seen["events"] if e["opens"]}
    clones = [e for e in seen["events"] if e["name"].startswith("danstick Player ") and e["opens"]]
    assert clones, f"the game could open no clone: {seen}"
    assert "28de:11ff" not in opened, f"the game could open Steam Input's pad: {seen}"
    assert "2dc8:3106" not in opened, f"the game could open the seated pad itself: {seen}"
    assert not [h for h in seen["hidraw"] if h["opens"]], f"the game could open a hidraw: {seen}"
    if hid:
        assert hid.node in {h["node"] for h in seen["hidraw"]}, "the uhid pad's hidraw was not there to cover"


# raises: only a leak is the known failure; anything else, an absent node included, fails outright.
@pytest.mark.xfail(
    strict=True, raises=AssertionError, reason="danstick#57: a hidraw made after exec is the host's own node"
)
def test_a_hidraw_made_after_the_game_started_is_covered_too(fixed, sdl):
    if not _uhid():
        pytest.skip("no /dev/uhid here")
    with FakePad("E2E Late Pad", vendor=0x2DC8, product=0x3106) as pad:
        picker = _seated(fixed, sdl, pad)
        try:
            # The game looks only once the node is made (by devtmpfs or by UhidPad's mknod), never on a timer.
            late = OPENS.replace("import glob", "import sys; sys.stdin.readline()\nimport glob")
            game = subprocess.Popen(
                ["danstick", "exec", "--", sys.executable, "-c", late],
                env={**os.environ, **fixed.env, **LAUNCH},
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                text=True,
            )
            time.sleep(1)
            if game.poll() is not None:
                pytest.fail("the game was gone before the late hidraw was made")
            hid = UhidPad("E2E Late Puck")
            try:
                out, _ = game.communicate("go\n", timeout=60)
            finally:
                hid.close()
        finally:
            picker.close()
    seen = json.loads(out.strip().splitlines()[-1])
    late = [h for h in seen["hidraw"] if h["node"] == hid.node]
    if not late:
        pytest.fail(f"the late hidraw was not in the game's /dev to test: {seen}")
    assert not late[0]["opens"], seen


def test_sdl_under_steam_s_hint_lists_no_steam_pad_once_gotg_has_had_its_say(fixed, sdl):
    """Outside exec's sandbox (an environment that owns its session), the environment alone has to do it."""
    if not os.path.exists(os.environ.get("GOTG_E2E_LIBSDL3", "")):
        pytest.fail("no SDL3 here (GOTG_E2E_LIBSDL3): run this through `nix run .#test-controllers`")
    bare = {**STEAM, "DANSTICK_NO_ISOLATE": "1"}
    with (
        FakePad("Microsoft X-Box 360 pad 0", vendor=0x28DE, product=0x11FF, version=0x0001),
        FakePad("E2E Steam Pad", vendor=0x2DC8, product=0x3106) as pad,
    ):
        picker = _seated(fixed, sdl, pad)
        try:
            steam = _game(fixed, SDL_LISTS, bare, nested=False)
            gotg = _game(fixed, SDL_LISTS, {"DANSTICK_NO_ISOLATE": "1", **GOTG}, nested=False)
        finally:
            picker.close()
    assert "28de:11ff" in steam, f"Steam's hint did not let its pad through, so this reproduces nothing: {steam}"
    assert "28de:11ff" not in gotg, f"SDL still lists Steam Input's pad: {gotg}"
    assert "045e:028e" in gotg, f"and the clones went with it: {gotg}"
