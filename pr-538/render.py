"""Before/after for GOTG #538 and danstick #61, from each tree's real keys.py/hush.py."""

import json
import os
import subprocess
import sys
import tempfile

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402

BEFORE, AFTER, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
FIXTURE = os.path.join(AFTER, "tests/ui/fixtures/input-devices-two-pads.txt")

PUCK = {"player": 1, "name": "Steam Controller", "node": "hidraw2"}
CASES = [
    ("Puck seated; keyboard seat with no node\n(what danstick 084e509 reported)",
     [PUCK, {"player": 2, "name": "Keyboard and Mouse", "keyboard": True, "node": ""}]),
    ("Puck seated; keyboard seat taken by\nthe Puck's lizard keyboard (event1)",
     [PUCK, {"player": 2, "name": "Keyboard and Mouse", "keyboard": True, "keyboards": ["event1"]}]),
    ("Puck seated; keyboard seat taken by\nthe desk keyboard (event9)",
     [PUCK, {"player": 2, "name": "Keyboard and Mouse", "keyboard": True, "keyboards": ["event9"]}]),
]

PROBE = r"""
import json, sys
from gotg_ui import keys, hush
players, text, sysroot = json.loads(sys.argv[1]), open(sys.argv[2]).read(), sys.argv[3]
if hasattr(keys, "heard"):
    print(json.dumps(keys.drives(players, True, hush.pads_own(players, text, sysroot))))
else:
    print(json.dumps(keys.drives(players, True)))
"""


def sysroot() -> str:
    root = tempfile.mkdtemp()
    dev = os.path.join(root, "devices/usb1/1-2/1-2:1.2/0003:28DE:1304.0007")
    os.makedirs(dev)
    with open(os.path.join(dev, "uevent"), "w") as f:
        f.write("HID_ID=0003:000028DE:00001304\nHID_UNIQ=\n")
    os.makedirs(os.path.join(root, "class/hidraw/hidraw2"))
    os.symlink(dev, os.path.join(root, "class/hidraw/hidraw2/device"))
    return root


def drives(tree: str, players: list, root: str) -> bool:
    out = subprocess.run(
        [sys.executable, "-I", "-c", f"import sys; sys.path.insert(0, {os.path.join(tree, 'src/ui')!r}); " + PROBE,
         json.dumps(players), FIXTURE, root],
        capture_output=True, text=True, check=True, env={**os.environ, "PYGAME_HIDE_SUPPORT_PROMPT": "1"},
    )
    return json.loads(out.stdout.strip().splitlines()[-1])


def picker_png() -> None:
    root = sysroot()
    rows = [(label, drives(BEFORE, p, root), drives(AFTER, p, root)) for label, p in CASES]
    fig, axes = plt.subplots(1, 2, figsize=(12, 4.2))
    for ax, (title, col) in zip(axes, [("Before: development (keys.drives)", 1), ("After: PR #538 (keys.heard)", 2)]):
        ax.set_axis_off()
        ax.set_title(title, fontsize=13, weight="bold")
        for i, row in enumerate(rows):
            y = 0.82 - i * 0.3
            ok = row[col]
            ax.text(0.0, y, row[0], fontsize=10, va="center")
            ax.text(0.78, y, "keys drive" if ok else "keys refused", fontsize=11, va="center", weight="bold",
                    color="#b3261e" if (ok and i == 1) else ("#1b6e3a" if not ok or i == 2 else "#555"),
                    bbox=dict(boxstyle="round", fc="#f3f3f3", ec="#ccc"))
    fig.text(0.5, 0.02, "Each row: danstick's players[] given to the tree's real keys/hush (fixture /proc from "
             "tests/ui). Red: a pad's own keyboard driving the picker, so one d-pad press moves twice.",
             ha="center", fontsize=9)
    fig.tight_layout(rect=(0, 0.06, 1, 1))
    fig.savefig(os.path.join(OUT, "picker-keys.png"), dpi=110)


def danstick_png() -> None:
    fig, axes = plt.subplots(2, 1, figsize=(12, 4.8), sharex=True)
    events = [(0.0, "space down on\nlizard keyboard\n(still read)"), (0.4, "pad appears:\nkeyboard becomes its sibling,\ngrabbed, no longer read")]
    for ax, (title, claim) in zip(axes, [("Before: danstick 084e509", True), ("After: danstick #61", False)]):
        ax.set_title(title, loc="left", fontsize=12, weight="bold")
        ax.set_ylim(0, 1)
        ax.set_yticks([])
        ax.axhline(0.5, color="#999", lw=1)
        for t, label in events:
            ax.plot([t], [0.5], "o", color="#333")
            ax.text(t + 0.03, 0.6, label, fontsize=8.5, va="bottom")
        if claim:
            ax.barh(0.5, 1.5, height=0.12, left=0.0, color="#f2b8b5")
            ax.plot([1.5], [0.5], "s", color="#b3261e", ms=9)
            ax.text(1.53, 0.25, "hold runs on (no key-up ever read)\n-> claim: player 2 'Keyboard and Mouse'",
                    fontsize=9, color="#b3261e", weight="bold")
        else:
            ax.barh(0.5, 0.4, height=0.12, left=0.0, color="#c4e7c9")
            ax.text(0.45, 0.25, "Hold.retain drops the press it can no longer read -> frac 0, no claim;\n"
                    "a claim from a desk keyboard names it: keyboards: [\"eventN\"]", fontsize=9, color="#1b6e3a",
                    weight="bold")
    axes[1].set_xlim(-0.05, 3.2)
    axes[1].set_xlabel("seconds (hold length 1.5 s, GOTG's pair_hold)")
    fig.text(0.5, 0.01, "Diagram of journey a_pads_own_keyboard_never_takes_the_keyboard_seat (daemon_journey.rs)",
             ha="center", fontsize=9)
    fig.tight_layout(rect=(0, 0.04, 1, 1))
    fig.savefig(os.path.join(OUT, "danstick-hold.png"), dpi=110)


picker_png()
danstick_png()
