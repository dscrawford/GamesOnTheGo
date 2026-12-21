"""The pad as page navigation: padnav's presses, spatial's choice of neighbour, the stream's held-back pad."""

from __future__ import annotations

import json
import shutil
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent.parent
STATIC = ROOT / "src/gotg/service/static"

pytestmark = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")

PAD = """
const pad = (pressed = [], axes = [0, 0]) => ({
  buttons: Array.from({ length: 17 }, (_, i) => ({ pressed: pressed.includes(i), value: pressed.includes(i) ? 1 : 0 })),
  axes,
});
const run = (frames) => {
  let memo = null;
  return frames.map(([t, p]) => { const s = n.step(memo, n.held(p), t); memo = s.memo; return s.actions; });
};
"""


def js(module: str, body: str):
    script = f"import * as n from {json.dumps(str(STATIC / module))};{PAD}console.log(JSON.stringify({body}));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def test_buttons_and_the_stick_are_named():
    assert sorted(js("js/padnav.js", "[...n.held(pad([0, 4, 7, 12]))]")) == ["a", "lb", "rt", "up"]
    assert sorted(js("js/padnav.js", "[...n.held(pad([], [0.9, 0.8]))]")) == ["down", "right"]
    # A stick resting a little off centre is not a move.
    assert js("js/padnav.js", "[...n.held(pad([], [0.3, -0.2]))]") == []


def test_the_press_that_reveals_a_pad_does_nothing():
    # Chrome shows a page a pad only once a button on it is pressed; that press is a baseline.
    assert js("js/padnav.js", "run([[0, pad([0])], [16, pad([0])], [32, pad()], [48, pad([0])]])") == [
        [],
        [],
        [],
        ["a"],
    ]


def test_a_press_is_one_action_and_a_held_direction_repeats():
    frames = "[[0, pad()], [10, pad([1])], [20, pad([1])], [600, pad([1])], [700, pad()]]"
    assert js("js/padnav.js", f"run({frames})") == [[], ["b"], [], [], []]
    held = "[[0, pad()], [10, pad([13])], [300, pad([13])], [410, pad([13])], [500, pad([13])], [540, pad([13])]]"
    # Fires on the press, again REPEAT_DELAY later, then every REPEAT_EVERY.
    assert js("js/padnav.js", f"run({held})") == [[], ["down"], [], ["down"], [], ["down"]]


GRID = [{"x": 100 * c, "y": 200 * r, "w": 90, "h": 190} for r in range(2) for c in range(4)]


@pytest.mark.parametrize(
    ("start", "direction", "expected"),
    [
        (0, "right", 1),
        (0, "down", 4),
        (5, "up", 1),
        (5, "left", 4),
        (3, "right", -1),
        (0, "up", -1),
    ],
)
def test_a_move_takes_the_neighbour_that_way(start, direction, expected):
    others = [b for i, b in enumerate(GRID) if i != start]
    got = js("js/spatial.js", f"n.nearest({json.dumps(GRID[start])}, {json.dumps(others)}, {json.dumps(direction)})")
    index = -1 if got < 0 else GRID.index(others[got])
    assert index == expected


def test_down_prefers_what_is_straight_below_to_what_is_nearer_aside():
    here = {"x": 0, "y": 0, "w": 100, "h": 30}
    below = {"x": 0, "y": 200, "w": 100, "h": 30}
    aside = {"x": 300, "y": 40, "w": 100, "h": 30}
    assert js("js/spatial.js", f"n.nearest({json.dumps(here)}, {json.dumps([aside, below])}, 'down')") == 1


def test_the_press_that_started_a_stream_never_reaches_the_host():
    body = """(() => {
      const IDLE = p.IDLE;
      const a = { ...IDLE, buttons: 0x1000 };
      let latched = new Set([0]);
      const out = [];
      for (const s of [a, a, IDLE, a]) {
        const r = p.heldBack(latched, 0, s);
        latched = r.latched;
        out.push(r.state.buttons);
      }
      out.push(p.heldBack(new Set([0]), 1, a).state.buttons);
      return out;
    })()"""
    script = f"import * as p from {json.dumps(str(STATIC / 'stream/pads.js'))};console.log(JSON.stringify({body}));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    # Held through the start: idle. Let go, then pressed again: the game's.
    # Another pad was never held back.
    assert json.loads(run.stdout) == [0, 0, 0, 0x1000, 0x1000]


def test_the_scripts_parse():
    for name in ("js/gamepad.js", "js/main.js", "stream/app.js", "stream/bar.js", "stream/touchpad.js"):
        subprocess.run(["node", "--check", str(STATIC / name)], check=True)


def bar(body: str):
    script = f"import * as b from {json.dumps(str(STATIC / 'stream/bar.js'))};console.log(JSON.stringify({body}));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def test_a_running_stream_takes_every_key_from_the_bar_but_the_ways_out():
    keys = ["ArrowLeft", "ArrowDown", "Enter", " ", "Tab", "Unidentified", "Escape", "F11"]
    assert bar(f"{json.dumps(keys)}.map((k) => b.swallowed(k, true))") == [True] * 6 + [False, False]
    assert bar(f"{json.dumps(keys)}.some((k) => b.swallowed(k, false))") is False


def test_the_bar_goes_away_mid_stream_and_a_touch_brings_it_back():
    # now is far from 0: performance.now() and a touch at 0 are both real times.
    assert bar(
        "[b.shown(false, null, 10000), b.shown(true, null, 10000), b.shown(true, 9000, 10000),"
        " b.shown(true, 10000 - b.HIDE_AFTER_MS, 10000)]"
    ) == [True, False, True, False]


def test_the_fullscreen_button_says_which_way_it_goes():
    assert bar("[b.fullLabel(false), b.fullLabel(true)]") == ["Fullscreen", "Exit fullscreen"]


def touch(body: str):
    script = (
        f"import * as t from {json.dumps(str(STATIC / 'stream/touch.js'))};"
        f"import * as p from {json.dumps(str(STATIC / 'stream/pads.js'))};"
        f"console.log(JSON.stringify({body}));"
    )
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def test_the_on_screen_stick_rests_in_the_middle_and_stops_at_the_ring():
    assert touch("[t.stickAxes(5, -5, 100), t.stickAxes(50, 0, 100), t.stickAxes(0, 300, 100)]") == [
        {"x": 0, "y": 0},
        {"x": 0.5, "y": 0},
        {"x": 0, "y": 1},
    ]
    # Out at a diagonal it is still a unit circle, not the square's corner.
    x, y = touch("Object.values(t.stickAxes(300, -300, 100))")
    assert abs(x * x + y * y - 1) < 1e-9 and x > 0 > y


def test_the_on_screen_dpad_holds_one_direction_or_a_diagonal():
    thumbs = "[[0, -40], [40, 0], [0, 40], [-40, 0], [30, -30], [-30, 30], [5, 5]]"
    assert touch(f"{thumbs}.map(([x, y]) => t.dpadHeld(x, y, 50))") == [
        [12],
        [15],
        [13],
        [14],
        [12, 15],
        [13, 14],
        [],
    ]


def test_the_on_screen_controller_reaches_the_host_as_a_360_pad():
    # A and RT held, stick hard up: A's flag, a full trigger, and the host's up is +y.
    assert touch("p.stateOf(t.touchPad([t.A, t.RT, t.START], { x: 0, y: -1 }))") == {
        "buttons": 0x1000 | 0x0010,
        "lt": 0,
        "rt": 255,
        "lx": 0,
        "ly": 32767,
        "rx": 0,
        "ry": 0,
    }
    assert touch("t.BUTTONS.map((b) => b.label)") == ["A", "B", "X", "Y", "LB", "RB", "LT", "RT", "Back", "Start"]


def test_the_on_screen_controller_shows_on_a_touch_screen_with_no_pad_unless_toggled():
    cases = [
        {"streaming": False, "coarse": True, "pads": 0},
        {"streaming": True, "coarse": True, "pads": 0},
        {"streaming": True, "coarse": True, "pads": 1},
        {"streaming": True, "coarse": False, "pads": 0},
        {"streaming": True, "coarse": False, "pads": 1, "chosen": True},
        {"streaming": True, "coarse": True, "pads": 0, "chosen": False},
        {"streaming": False, "coarse": True, "pads": 0, "chosen": True},
    ]
    assert touch(f"{json.dumps(cases)}.map(t.touchShown)") == [False, True, False, False, True, False, False]
    assert touch("[t.touchLabel(true), t.touchLabel(false)]") == ["Hide controls", "Touch controls"]
