#!/usr/bin/env python3
"""A virtual Xbox 360 pad that plays badly on purpose.

Clones the identity of the wired Microsoft pad, because that is the one GUID
every SDL build maps out of the box — the emulator under test must bind it
with no per-machine configuration. Created before the emulator starts, so SDL
finds it by scanning /dev/input and container/udev hotplug quirks never come
into play.

The input script is deliberately dumb: wait out the boot, mash START to get
past a title screen, then wiggle the stick and tap A until told to stop,
pressing START twice every so often: a title that takes only START (Mario
Party 4 USA) would otherwise depend on three early presses, and a game
already playing pauses and resumes. A game can name more buttons
(qaMashButtons, handed over in --mash-buttons-file), each pressed once per
cycle after A, for a first prompt that A and START never answer. The
point is not to play the game — it is to move pixels, so a recording that
stays frozen through this window means the inputs never reached the game.

With --chord-file, both shoulders and Start are held together for
--chord-seconds once that file appears: the kill switch's chord, for a run
grading the overlay's exit ring. Held for less than the kill switch's hold,
so the ring is drawn and nothing is stopped. Nothing else here holds two
buttons at once, so the chord cannot happen by accident.
"""

import argparse
import json
import pathlib
import signal
import sys
import time

from evdev import AbsInfo, UInput
from evdev import ecodes as e

CAPABILITIES = {
    e.EV_KEY: [
        e.BTN_SOUTH, e.BTN_EAST, e.BTN_NORTH, e.BTN_WEST,
        e.BTN_TL, e.BTN_TR, e.BTN_SELECT, e.BTN_START, e.BTN_MODE,
        e.BTN_THUMBL, e.BTN_THUMBR,
    ],
    e.EV_ABS: [
        (e.ABS_X, AbsInfo(0, -32768, 32767, 16, 128, 0)),
        (e.ABS_Y, AbsInfo(0, -32768, 32767, 16, 128, 0)),
        (e.ABS_RX, AbsInfo(0, -32768, 32767, 16, 128, 0)),
        (e.ABS_RY, AbsInfo(0, -32768, 32767, 16, 128, 0)),
        (e.ABS_Z, AbsInfo(0, 0, 255, 0, 0, 0)),
        (e.ABS_RZ, AbsInfo(0, 0, 255, 0, 0, 0)),
        (e.ABS_HAT0X, AbsInfo(0, -1, 1, 0, 0, 0)),
        (e.ABS_HAT0Y, AbsInfo(0, -1, 1, 0, 0, 0)),
    ],
}

START_EVERY = 5  # stick cycles, about 2.5 s each

# SDL's names for this pad's buttons, shared with the env's check of
# qaMashButtons. SDL's 360 mapping reads x from BTN_NORTH and y from BTN_WEST.
BUTTONS = {
    name: getattr(e, code)
    for name, code in json.loads(pathlib.Path(__file__).with_name("buttons.json").read_text()).items()
}

running = True
stick_hold = 0.4
chord = None  # (path, seconds) until the chord has been held, then None


def stop(_sig, _frame):
    global running
    running = False


def pause(ui, seconds):
    """Sleep, in slices short enough that the chord starts within a frame or
    so of its file appearing, whatever the script was in the middle of."""
    global chord
    until = time.monotonic() + seconds
    while running:
        if chord and pathlib.Path(chord[0]).exists():
            held = chord[1]
            chord = None
            buttons = (e.BTN_TL, e.BTN_TR, e.BTN_START)
            for button in buttons:
                ui.write(e.EV_KEY, button, 1)
            ui.syn()
            print(f"pad: chord held for {held}s", flush=True)
            time.sleep(held)
            for button in buttons:
                ui.write(e.EV_KEY, button, 0)
            ui.syn()
        left = until - time.monotonic()
        if left <= 0:
            return
        time.sleep(min(left, 0.05))


def press(ui, button, hold=0.15):
    ui.write(e.EV_KEY, button, 1)
    ui.syn()
    pause(ui, hold)
    ui.write(e.EV_KEY, button, 0)
    ui.syn()


def stick(ui, x, y, hold=None):
    if hold is None:
        hold = stick_hold
    ui.write(e.EV_ABS, e.ABS_X, x)
    ui.write(e.EV_ABS, e.ABS_Y, y)
    ui.syn()
    pause(ui, hold)


def mash_buttons(names):
    """The evdev codes for SDL button names, refusing any this pad lacks."""
    unknown = [n for n in names if n not in BUTTONS]
    if unknown:
        raise SystemExit(f"pad: no button {', '.join(unknown)} on this pad (it has {', '.join(BUTTONS)})")
    return [BUTTONS[n] for n in names]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ready-file", required=True)
    ap.add_argument("--boot-wait", type=float, default=15.0)
    # Seconds in a file written once the game is built: its own wait, when it
    # has one, is known only then.
    ap.add_argument("--boot-wait-file")
    # The session's start (`date +%s.%N`), which the boot wait counts from.
    # Counted from the pad's creation it also spent the build: 150 s after a
    # 97 s build mashed Star Fox Adventures onto Exit To Desktop.
    ap.add_argument("--recording-start-file")
    # Button names, one per line, written before the boot-wait file.
    ap.add_argument("--mash-buttons-file")
    # Seconds per stick direction, written with the mash buttons; empty for
    # the default.
    ap.add_argument("--stick-hold-file")
    ap.add_argument("--chord-file")
    ap.add_argument("--chord-seconds", type=float, default=3.0)
    args = ap.parse_args()
    global chord, stick_hold
    if args.chord_file:
        chord = (args.chord_file, args.chord_seconds)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    ui = UInput(
        CAPABILITIES,
        name="Microsoft X-Box 360 pad",
        vendor=0x045E,
        product=0x028E,
        version=0x110,
    )
    # ui.device is evdev looking its own creation back up in /dev/input, which
    # needs udev and so comes back None in a container. The pad is real either
    # way — SDL finds it by scanning /dev/input — so this is only a label.
    where = getattr(ui.device, "path", None) or ui.devnode or "(no udev)"
    print(f"pad: created {where}", flush=True)
    pathlib.Path(args.ready_file).touch()
    created = time.monotonic()

    boot_wait = args.boot_wait
    if args.boot_wait_file:
        wait_file = pathlib.Path(args.boot_wait_file)
        while running and not wait_file.exists():
            pause(ui, 0.1)
        if wait_file.exists():
            boot_wait = float(wait_file.read_text().strip())
        print(f"pad: boot wait {boot_wait:g}s", flush=True)
    extra = []
    if args.mash_buttons_file and pathlib.Path(args.mash_buttons_file).exists():
        names = pathlib.Path(args.mash_buttons_file).read_text().split()
        extra = mash_buttons(names)
        if names:
            print(f"pad: also mashing {' '.join(names)}", flush=True)
    hold_file = pathlib.Path(args.stick_hold_file) if args.stick_hold_file else None
    if hold_file and hold_file.exists() and hold_file.read_text().strip():
        stick_hold = float(hold_file.read_text())
        print(f"pad: stick held {stick_hold:g}s", flush=True)
    start_file = pathlib.Path(args.recording_start_file) if args.recording_start_file else None
    while start_file and running and not (start_file.exists() and start_file.read_text().strip()):
        pause(ui, 0.1)
    if start_file and running:
        pause(ui, float(start_file.read_text()) + boot_wait - time.time())
    else:
        pause(ui, boot_wait - (time.monotonic() - created))

    for _ in range(3):
        if not running:
            break
        press(ui, e.BTN_START)
        pause(ui, 1.5)

    # A before anything moves the selection. The recomp launchers open on
    # their own "Start game" item, and the loop below moves the stick four
    # times before it first presses anything -- so it walked down the menu
    # and pressed A on Exit, which looked like the game quitting on its own
    # a few seconds after the inputs began.
    for _ in range(3):
        if not running:
            break
        press(ui, e.BTN_SOUTH)
        pause(ui, 1.0)

    full = 32767
    cycle = 0
    while running:
        cycle += 1
        # About every 15 s, START and START again: a pause opened and closed.
        if cycle % START_EVERY == 0:
            for _ in range(2):
                if running:
                    press(ui, e.BTN_START)
                    pause(ui, 1.5)
        for x, y in [(-full, 0), (full, 0), (0, -full), (0, full), (0, 0)]:
            if not running:
                break
            stick(ui, x, y)
        for button in [e.BTN_SOUTH, *extra]:
            if running:
                press(ui, button)
                pause(ui, 0.3)

    stick(ui, 0, 0, hold=0)
    ui.close()
    print("pad: closed", flush=True)
    return 0


if __name__ == "__main__":
    sys.exit(main())
