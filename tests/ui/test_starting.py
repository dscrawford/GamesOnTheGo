"""Property under test: GOTG's window stays for as long as the client runs,
for every verb, and hears when a play has started."""

from __future__ import annotations

import os
import stat

from gotg_ui import launch, starting, stay_window
from gotg_ui.catalog import Game

GAME = Game(id="usa.zelda", platform="n64", title="A Game", handler="single_file")


def test_said_is_the_last_word_written(tmp_path):
    path = tmp_path / "starting"
    assert starting.said(str(path)) is None
    path.write_text("")
    assert starting.said(str(path)) is None
    path.write_text("preparing\n")
    assert starting.said(str(path)) == "preparing"


def client(tmp_path, body: str) -> str:
    path = tmp_path / "fake-gotg"
    path.write_text(f"#!/bin/sh\n{body}\n")
    path.chmod(path.stat().st_mode | stat.S_IXUSR)
    return str(path)


def stays(monkeypatch):
    seen = []

    def stay(title, path, child, going):
        while child.poll() is None and not going():
            pass
        seen.append((title, path and starting.said(path), path and os.path.basename(path)))

    monkeypatch.setattr(stay_window, "stay", stay)
    return seen


def test_the_window_stays_until_the_client_ends(tmp_path, monkeypatch):
    seen = stays(monkeypatch)
    monkeypatch.setenv(
        "GOTG_BIN", client(tmp_path, 'echo preparing >"$GOTG_STARTING"; echo started >"$GOTG_STARTING"; sleep 0.2')
    )
    assert launch.run_and_wait(GAME) == ("back", None)
    assert seen == [("A Game", "started", "starting")]


def test_every_verb_keeps_the_window_and_only_a_play_says_when_it_started(tmp_path, monkeypatch):
    seen = stays(monkeypatch)
    monkeypatch.setenv("GOTG_BIN", client(tmp_path, '[ -z "${GOTG_STARTING:-}" ]'))
    assert launch.run_and_wait(GAME, "configure")[0] == "back"
    assert seen == [("A Game", None, None)]


def test_without_pygame_the_wait_still_ends_with_the_client(tmp_path, monkeypatch):
    import subprocess
    import sys

    monkeypatch.setitem(sys.modules, "pygame", None)
    child = subprocess.Popen(["sleep", "0.2"])
    stay_window.stay("A Game", None, child, lambda: False)
    assert child.poll() == 0


def test_without_pygame_a_session_ending_lets_go_at_once(monkeypatch):
    import subprocess
    import sys

    monkeypatch.setitem(sys.modules, "pygame", None)
    child = subprocess.Popen(["sleep", "30"])
    try:
        stay_window.stay("A Game", None, child, lambda: True)
        assert child.poll() is None
    finally:
        child.kill()
        child.wait()


def test_a_step_is_what_follows_preparing():
    assert starting.step("preparing Compiling the game code 10%") == "Compiling the game code 10%"
    assert starting.step("preparing") is None
    assert starting.step("preparing   ") is None
    assert starting.step("started") is None
    assert starting.step(None) is None
    assert starting.step("preparingX") is None


def test_a_step_is_printable_and_fits():
    assert starting.step("preparing a\x1b[0mb\tc") == "a[0mbc"
    long = starting.step("preparing " + "x" * 500)
    assert long is not None and len(long) == starting.STEP_CHARS and long.endswith("…")


def test_a_step_written_by_a_setup_reaches_the_window(tmp_path, monkeypatch):
    seen = stays(monkeypatch)
    monkeypatch.setenv("GOTG_BIN", client(tmp_path, 'echo "preparing Compiling the game code 10%" >"$GOTG_STARTING"'))
    launch.run_and_wait(GAME)
    assert seen[0][1] == "preparing Compiling the game code 10%"
