"""The overlay's save-state slots land in the files the overlay lists.

On the Deck the overlay logged "saving a state into slot 1" and RetroArch
wrote `usa.mario_party_3.state`, its slot 0: RetroArch sets the slot to 0
whenever content loads, so the `state_slot = "1"` in gotg.cfg never held, and
the overlay listed `.state1`, which nothing wrote. Here the real RetroArch
runs headless on the N64 platform's own settings, with the 2048 core, which
needs no content. The real `gotg-killswitch --press-states` presses the slot
keys on its uinput keyboard, the same keyboard and the same presses as the
menu's, and RetroArch reads that keyboard through evdev.

The pod has no udev, and RetroArch's udev driver only takes a device udev
calls a keyboard; RetroArch runs in a bwrap whose /run/udev says so for the
overlay's keyboard alone.
"""

from __future__ import annotations

import json
import os
import pathlib
import select
import shutil
import subprocess
import time

import pytest
from conftest import _cannot

KEYBOARD = "gotg overlay keyboard"
# RetroArch up, its keyboard found, the core running.
STARTED = 20.0
WRITTEN = 10.0


def _bundle() -> pathlib.Path:
    path = os.environ.get("GOTG_E2E_RETROARCH", "")
    if not path or not os.path.isfile(os.path.join(path, "gotg.cfg")):
        _cannot("GOTG_E2E_RETROARCH does not name the RetroArch bundle (nix/packages.nix)")
    if not (os.environ.get("GOTG_KILLSWITCH_BIN") or shutil.which("gotg-killswitch")):
        _cannot("gotg-killswitch is not on PATH")
    if not os.access("/dev/uinput", os.W_OK):
        _cannot("no writable /dev/uinput")
    return pathlib.Path(path)


def _spec(states: dict) -> str:
    """What saves_states_spec hands the overlay (lib/saves-states.sh)."""
    spec = f"slots={states['slots']};save={'+'.join(states['save'])};load={'+'.join(states['load'])}"
    if states.get("up"):
        spec += f";up={'+'.join(states['up'])};down={'+'.join(states['down'])}"
    return spec


def _keyboard_node(deadline: float) -> tuple[str, str]:
    """The overlay keyboard's event node and its major:minor."""
    while time.monotonic() < deadline:
        for sys_dir in pathlib.Path("/sys/class/input").glob("event*"):
            try:
                name = (sys_dir / "device" / "name").read_text().strip()
            except OSError:
                continue
            if name == KEYBOARD:
                return sys_dir.name, (sys_dir / "dev").read_text().strip()
        time.sleep(0.1)
    pytest.fail(f"no {KEYBOARD!r} in /sys/class/input")


def _wait(what, seconds: float, why: str):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        found = what()
        if found:
            return found
        time.sleep(0.1)
    pytest.fail(why)


class Presser:
    """`gotg-killswitch --press-states SPEC`, answering a line per press."""

    def __init__(self, spec: str):
        binary = os.environ.get("GOTG_KILLSWITCH_BIN") or shutil.which("gotg-killswitch")
        self.proc = subprocess.Popen(
            [binary, "--press-states", spec],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            text=True,
            bufsize=1,
        )
        assert self.read(5.0) == "ready", "the overlay keyboard was not made"

    def read(self, seconds: float) -> str:
        ready, _, _ = select.select([self.proc.stdout], [], [], seconds)
        return self.proc.stdout.readline().strip() if ready else ""

    def press(self, line: str) -> None:
        self.proc.stdin.write(line + "\n")
        self.proc.stdin.flush()
        assert self.read(10.0) == f"pressed {line}", f"{line} was not pressed"

    def close(self) -> None:
        self.proc.stdin.close()
        try:
            self.proc.wait(5)
        except subprocess.TimeoutExpired:
            self.proc.kill()


def test_each_overlay_slot_saves_and_loads_its_own_retroarch_file(tmp_path):
    bundle = _bundle()
    states = json.loads((bundle / "states.json").read_text())
    assert states["slots"] >= 2, states
    assert states["files"] == "states/{game}.state{slot}", states

    presser = Presser(_spec(states))
    retroarch = None
    try:
        event, devnum = _keyboard_node(time.monotonic() + 5.0)
        udev = tmp_path / "udev"
        (udev / "data").mkdir(parents=True)
        (udev / "data" / f"c{devnum}").write_text("E:ID_INPUT=1\nE:ID_INPUT_KEY=1\nE:ID_INPUT_KEYBOARD=1\n")
        # Only the overlay's keyboard: the node's other devices are other tests' pads.
        state = tmp_path / "state"
        (state / "states").mkdir(parents=True)
        (state / "saves").mkdir()
        ra = tmp_path / "ra"
        ra.mkdir()
        (ra / "retroarch.cfg").write_text("# RetroArch's own\n")
        gotg = (bundle / "gotg.cfg").read_text() + "".join(
            f'{k} = "{v}"\n'
            for k, v in {
                "savestate_directory": state / "states",
                "savefile_directory": state / "saves",
                "system_directory": state,
            }.items()
        )
        (ra / "gotg.cfg").write_text(gotg)
        (ra / "headless.cfg").write_text(
            "".join(
                f'{k} = "{v}"\n'
                for k, v in {
                    "video_driver": "null",
                    "audio_driver": "null",
                    "audio_enable": "false",
                    "midi_driver": "null",
                    "input_driver": "udev",
                    "menu_driver": "rgui",
                    "config_save_on_exit": "false",
                }.items()
            )
        )
        log = ra / "retroarch.log"
        env = dict(os.environ, HOME=str(tmp_path), QT_QPA_PLATFORM="offscreen")
        retroarch = subprocess.Popen(
            [
                str(bundle / "bwrap"),
                "--dev-bind", "/", "/",
                "--tmpfs", "/run",
                "--bind", str(udev), "/run/udev",
                str(bundle / "retroarch"),
                "--verbose",
                "--log-file", str(log),
                "--config", str(ra / "retroarch.cfg"),
                "--appendconfig", f"{ra / 'gotg.cfg'}|{ra / 'headless.cfg'}",
                "-L", str(bundle / "core.so"),
            ],
            env=env,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )  # fmt: skip

        def text() -> str:
            return log.read_text(errors="replace") if log.exists() else ""

        _wait(
            lambda: "Redirecting save state" in text() and event in text(),
            STARTED,
            f"RetroArch never ran with the overlay keyboard ({event}):\n{text()[-3000:]}",
        )
        time.sleep(1.0)
        assert retroarch.poll() is None, f"RetroArch exited:\n{text()[-3000:]}"

        written = state / "states"
        for slot in (1, 2):
            presser.press(f"save {slot}")
            _wait(
                lambda slot=slot: (written / f"2048.state{slot}").exists(),
                WRITTEN,
                f"slot {slot} wrote {sorted(p.name for p in written.iterdir())}:\n{text()[-3000:]}",
            )
        assert not (written / "2048.state").exists(), "a press landed in RetroArch's slot 0"
        for slot in (2, 1):
            presser.press(f"load {slot}")
            want = f'Loading state "{written / f"2048.state{slot}"}"'
            _wait(lambda want=want: want in text(), WRITTEN, f"slot {slot} not loaded:\n{text()[-3000:]}")
        assert "Failed to load state" not in text()
        assert sorted(p.name for p in written.glob("*.state*") if not p.name.endswith(".png")) == [
            "2048.state1",
            "2048.state2",
        ]
    finally:
        presser.close()
        if retroarch is not None and retroarch.poll() is None:
            retroarch.terminate()
            try:
                retroarch.wait(5)
            except subprocess.TimeoutExpired:
                retroarch.kill()
