"""Property under test: the picker's "Starting" window stays until the client
says the game is next, and never outlives a client that will not say so."""

from __future__ import annotations

import os
import stat

import pytest

from gotg_ui import launch, starting
from gotg_ui.catalog import Game

GAME = Game(id="usa.zelda", platform="n64", title="A Game", handler="single_file")


@pytest.mark.parametrize(
    ("word", "waited", "gone", "want"),
    [
        (None, 0.0, False, False),
        (None, starting.ACK_SECONDS, False, True),
        ("preparing", 3600.0, False, False),
        ("started", 0.0, False, True),
        ("preparing", 0.0, True, True),
    ],
)
def test_when_the_window_can_go(word, waited, gone, want):
    assert starting.over(word, waited, gone) is want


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


def test_a_play_is_held_until_the_client_says_started(tmp_path, monkeypatch):
    seen = []

    def hold(title, path, gone):
        while not starting.over(starting.said(path), 0.0, gone()):
            pass
        seen.append((title, starting.said(path), os.path.basename(path)))

    monkeypatch.setattr(starting, "hold", hold)
    monkeypatch.setenv(
        "GOTG_BIN", client(tmp_path, 'echo preparing >"$GOTG_STARTING"; echo started >"$GOTG_STARTING"; sleep 0.2')
    )
    assert launch.run_and_wait(GAME) == ("back", None)
    assert seen == [("A Game", "started", "starting")]


def test_a_client_that_ends_first_lets_the_window_go(tmp_path, monkeypatch):
    seen = []

    def hold(title, path, gone):
        while not starting.over(starting.said(path), 0.0, gone()):
            pass
        seen.append(starting.said(path))

    monkeypatch.setattr(starting, "hold", hold)
    monkeypatch.setenv("GOTG_BIN", client(tmp_path, 'echo preparing >"$GOTG_STARTING"; exit 1'))
    assert launch.run_and_wait(GAME)[0] == "back"
    assert seen == ["preparing"]


def test_only_a_play_is_held(tmp_path, monkeypatch):
    def hold(*_):
        raise AssertionError("held a verb that never says started")

    monkeypatch.setattr(starting, "hold", hold)
    monkeypatch.setenv("GOTG_BIN", client(tmp_path, '[ -z "${GOTG_STARTING:-}" ]'))
    assert launch.run_and_wait(GAME, "configure")[0] == "back"


def test_without_pygame_the_wait_still_ends(monkeypatch):
    import sys

    from gotg_ui import notice

    monkeypatch.setitem(sys.modules, "pygame", None)
    left = [2]

    def done():
        left[0] -= 1
        return left[0] <= 0

    notice.show(("a", "b"), done)
    assert left[0] == 0
