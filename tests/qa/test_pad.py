"""The QA pad's script, run against a recorder on a fake clock."""

import importlib.util
import os
import pathlib

import pytest

HERE = pathlib.Path(__file__).parent
PAD = pathlib.Path(os.environ.get("GOTG_QA_PAD", HERE.parents[1] / "src/client/qa/pad.py"))
SECONDS = 90.0
EPOCH = 1_798_323_777.0


def load(path=PAD):
    """A fresh copy of pad.py, so module globals start clean."""
    spec = importlib.util.spec_from_file_location("pad_under_test", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run(tmp_path, monkeypatch, buttons=None, path=PAD, stick_hold=None, recording_at=None):
    """The trace pad.py writes in its first SECONDS, one line per event."""
    pad = load(path)
    clock = [0.0]
    trace = []

    class Recorder:
        devnode = None
        device = None

        def __init__(self, *_args, **_kwargs):
            pass

        def write(self, kind, code, value):
            trace.append(f"{clock[0]:.3f} {kind} {code} {value}")

        def syn(self):
            trace.append(f"{clock[0]:.3f} syn")

        def close(self):
            trace.append("close")

    def sleep(seconds):
        clock[0] += seconds
        if recording_at is not None and clock[0] >= recording_at and not start.exists():
            start.write_text(f"{EPOCH + clock[0]:.3f}\n")
        if clock[0] >= SECONDS:
            pad.running = False

    start = tmp_path / "recording.start"

    monkeypatch.setattr(pad, "UInput", Recorder)
    monkeypatch.setattr(pad.time, "monotonic", lambda: clock[0])
    monkeypatch.setattr(pad.time, "time", lambda: EPOCH + clock[0])
    monkeypatch.setattr(pad.time, "sleep", sleep)
    monkeypatch.setattr(pad.signal, "signal", lambda *_: None)
    (tmp_path / "boot-wait").write_text("15\n")
    argv = ["pad.py", "--ready-file", str(tmp_path / "ready"), "--boot-wait-file", str(tmp_path / "boot-wait")]
    if buttons is not None:
        (tmp_path / "mash-buttons").write_text("".join(f"{b}\n" for b in buttons))
        argv += ["--mash-buttons-file", str(tmp_path / "mash-buttons")]
    if stick_hold is not None:
        (tmp_path / "stick-hold").write_text(stick_hold)
        argv += ["--stick-hold-file", str(tmp_path / "stick-hold")]
    if recording_at is not None:
        argv += ["--recording-start-file", str(start)]
    monkeypatch.setattr(pad.sys, "argv", argv)
    pad.main()
    return pad, trace


def downs(pad, trace):
    """The buttons pressed, in order."""
    names = {code: name for name, code in pad.BUTTONS.items()}
    return [
        names[int(c)]
        for _, kind, c, v in (t.split() for t in trace if t.count(" ") == 3)
        if int(kind) == pad.e.EV_KEY and v == "1"
    ]


def test_default_mash_is_the_recorded_sequence(tmp_path, monkeypatch):
    golden = (HERE / "fixtures/default-mash.txt").read_text()
    for buttons in (None, []):
        _, trace = run(tmp_path, monkeypatch, buttons)
        assert "\n".join(trace) + "\n" == golden


def test_extra_buttons_follow_a_each_cycle(tmp_path, monkeypatch):
    pad, trace = run(tmp_path, monkeypatch, ["b", "y"])
    pressed = downs(pad, trace)
    assert pressed[:6] == ["start"] * 3 + ["a"] * 3
    cycles, rest = 0, pressed[6:]
    while rest:
        cycles += 1
        if cycles % pad.START_EVERY == 0:
            assert rest[:2] == ["start", "start"]
            rest = rest[2:]
        assert rest[:3] == ["a", "b", "y"][: len(rest)]
        rest = rest[3:]
    assert cycles >= pad.START_EVERY


def test_x_and_y_are_where_sdl_maps_them(tmp_path, monkeypatch):
    pad = load()
    assert pad.mash_buttons(["a", "b", "x", "y"]) == [pad.e.BTN_SOUTH, pad.e.BTN_EAST, pad.e.BTN_NORTH, pad.e.BTN_WEST]


def test_every_name_is_a_button_the_pad_declares():
    pad = load()
    assert set(pad.BUTTONS.values()) == set(pad.CAPABILITIES[pad.e.EV_KEY])


def test_an_unknown_button_stops_the_pad(tmp_path, monkeypatch):
    with pytest.raises(SystemExit, match="no button circle on this pad"):
        run(tmp_path, monkeypatch, ["b", "circle"])


def first_press(trace):
    return float(next(t for t in trace if t.endswith(" 1") and t.count(" ") == 3).split()[0])


def test_the_boot_wait_counts_from_the_recording(tmp_path, monkeypatch):
    _, trace = run(tmp_path, monkeypatch, recording_at=40.0)
    assert 55.0 <= first_press(trace) < 55.2


def test_without_a_recording_file_it_counts_from_the_pad(tmp_path, monkeypatch):
    _, trace = run(tmp_path, monkeypatch)
    assert 15.0 <= first_press(trace) < 15.2


def stick_holds(pad, trace):
    """Seconds between one stick write and the next."""
    times = [float(t.split()[0]) for t in trace if t.count(" ") == 3 and t.split()[2] == str(pad.e.ABS_Y)]
    return [round(b - a, 3) for a, b in zip(times, times[1:])][:3]


def test_a_game_can_shorten_the_stick_hold(tmp_path, monkeypatch):
    pad, trace = run(tmp_path, monkeypatch, stick_hold="0.08\n")
    assert stick_holds(pad, trace) == [0.08] * 3


def test_an_empty_stick_hold_is_the_default(tmp_path, monkeypatch):
    pad, trace = run(tmp_path, monkeypatch, stick_hold="")
    assert stick_holds(pad, trace) == [0.4] * 3
