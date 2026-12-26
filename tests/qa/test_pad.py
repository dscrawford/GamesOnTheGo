"""The QA pad's script, run against a recorder on a fake clock."""

import importlib.util
import os
import pathlib

import pytest

HERE = pathlib.Path(__file__).parent
PAD = pathlib.Path(os.environ.get("GOTG_QA_PAD", HERE.parents[1] / "src/client/qa/pad.py"))
SECONDS = 90.0


def load(path=PAD):
    """A fresh copy of pad.py, so module globals start clean."""
    spec = importlib.util.spec_from_file_location("pad_under_test", path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def run(tmp_path, monkeypatch, buttons=None, path=PAD):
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
        if clock[0] >= SECONDS:
            pad.running = False

    monkeypatch.setattr(pad, "UInput", Recorder)
    monkeypatch.setattr(pad.time, "monotonic", lambda: clock[0])
    monkeypatch.setattr(pad.time, "sleep", sleep)
    monkeypatch.setattr(pad.signal, "signal", lambda *_: None)
    (tmp_path / "boot-wait").write_text("15\n")
    argv = ["pad.py", "--ready-file", str(tmp_path / "ready"), "--boot-wait-file", str(tmp_path / "boot-wait")]
    if buttons is not None:
        (tmp_path / "mash-buttons").write_text("".join(f"{b}\n" for b in buttons))
        argv += ["--mash-buttons-file", str(tmp_path / "mash-buttons")]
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
