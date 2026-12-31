"""Whether the keyboard may drive anything.

It used to be the one thing that always worked, underneath the rule that a
pad has to be published first -- and that was the hole the rule exists to
close, because a controller is a keyboard in hardware. These pin the new
answer: danstick seats the keyboard too, and until it has, the only key that
means anything is the one asking for the seat.
"""

from __future__ import annotations

from gotg_ui import keys
from gotg_ui.keys import KeyHold

SEATED = [{"player": 1, "name": "Keyboard", "icon": "keyboard", "keyboard": True}]
A_PAD = [{"player": 1, "name": "Xbox Wireless Controller", "icon": "xbox"}]


def test_a_keyboard_danstick_has_not_seated_drives_nothing():
    assert not keys.drives([])
    assert not keys.drives(None)
    assert not keys.drives(A_PAD), "a seated pad is not a seated keyboard"


def test_a_keyboard_danstick_has_seated_drives_everything():
    assert keys.drives(SEATED)
    # Whichever half of the daemon's vocabulary arrives: a `claim` names it,
    # a `state` flags it, and a front-end reading one of them reads half.
    assert keys.drives([{"player": 2, "keyboard": True}])
    assert keys.drives([{"player": 2, "name": "keyboard"}])
    assert keys.drives([{"player": 2, "icon": "keyboard"}])


def test_no_daemon_is_not_permission():
    """The pad rule learned this one the hard way.

    A daemon that is missing or down looks exactly like an unassigned
    controller typing into the picker, so "danstick is not here" cannot be the
    thing that lets a keyboard in.
    """
    assert not keys.drives(SEATED, connected=False)
    assert not keys.drives([], connected=False)


def test_the_override_is_the_one_way_out(monkeypatch):
    monkeypatch.setenv("GOTG_ANY_PAD", "1")
    assert keys.drives([], connected=False), "the override has to lift this too"


def test_a_seat_that_is_not_the_keyboards_is_not_the_keyboards():
    assert not keys.seated([{"player": 1, "name": "Keyboard Warrior Pad"}])
    assert not keys.seated([{"player": 1, "icon": "keyboard-mouse"}])
    assert keys.seated([{"player": 1, "name": " Keyboard "}])


def test_the_keyboards_own_seat_is_findable():
    """The door needs the number: everybody seated readies up, and a keyboard
    that could not would hold the room for ever."""
    assert keys.seat_of(SEATED) == 1
    assert keys.seat_of([{"player": 3, "keyboard": True}]) == 3
    assert keys.seat_of(A_PAD) is None
    assert keys.seat_of([]) is None


def test_the_keyboard_seat_names_the_nodes_that_took_it():
    taken = [{"player": 2, "keyboard": True, "keyboards": ["event10", "/dev/input/event13"]}]
    assert keys.keyboards(taken) == ["event10", "event13"]
    assert keys.keyboards(SEATED) == [], "asked for, not held for: nothing to name"
    assert keys.keyboards(A_PAD) == []


def test_a_keyboard_seat_a_seated_pads_own_keyboard_took_drives_nothing():
    """2026-12-30: player 1 a Puck, player 2 "Keyboard and Mouse", taken by
    the Puck's lizard keyboard; every d-pad press moved the picker twice."""
    puck = {"player": 1, "name": "Steam Controller", "node": "hidraw2"}
    lizard = {"player": 2, "keyboard": True, "keyboards": ["event1"]}
    assert not keys.drives([puck, lizard], pads_own={"event0", "event1"})
    assert keys.drives([puck, lizard], pads_own={"event0"}), "the desk's keyboard is still the keyboard"
    asked = {"player": 2, "keyboard": True}
    assert keys.drives([puck, asked], pads_own={"event1"}), "seat_keyboard names nobody, and drives"


# --- the space bar, held ------------------------------------------------------


def test_a_tap_on_space_is_still_the_menu():
    hold = KeyHold(seconds=0.6)
    hold.down(10.0)
    assert hold.up(10.2) is True


def test_space_held_the_whole_way_is_a_seat_and_not_a_tap():
    # danstick reads the space bar and seats the keyboard itself (EVENTS.md,
    # "A held space bar does the same thing, from anywhere"); the picker only
    # has to not open the menu when the key comes back up.
    hold = KeyHold(seconds=0.6)
    hold.down(10.0)
    assert hold.up(10.6) is False, "held its length: the keyboard's seat"


def test_nothing_asks_danstick_for_the_seat_any_more():
    # Two things timing one hold was two fills and a second seat_keyboard
    # danstick refused.
    assert not hasattr(KeyHold, "due")


def test_progress_fills_over_the_hold_and_is_nothing_when_nothing_is_held():
    hold = KeyHold(seconds=0.6)
    assert hold.progress(5.0) == 0.0
    hold.down(10.0)
    assert abs(hold.progress(10.3) - 0.5) < 1e-9
    assert hold.progress(11.0) == 1.0
    hold.up(11.0)
    assert hold.progress(11.0) == 0.0


def test_key_repeat_does_not_restart_the_hold():
    # A second KEYDOWN while the key is down is the repeat, not a new press.
    hold = KeyHold(seconds=0.6)
    hold.down(10.0)
    hold.down(10.5)
    assert hold.up(10.6) is False
