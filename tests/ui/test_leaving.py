"""Leaving GOTG takes intent, and a game played from the grid comes back to it."""

from __future__ import annotations

import fcntl
import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

import pytest

from gotg_ui import leaving
from gotg_ui.catalog import Game
from gotg_ui.launch import LaunchError, play_and_wait, run_and_wait
from gotg_ui.leaving import BACK, EXIT, HOLD_SECONDS, SAID_SECONDS, Leaving, after, read_word

SRC_UI = Path(__file__).resolve().parents[2] / "src" / "ui"


def game():
    return Game(id="usa.zelda", platform="n64", title="A Game", handler="single_file")


# --- B on the grid -----------------------------------------------------------


def test_a_tap_of_b_leaves_nothing_but_the_hint():
    tapped = Leaving().down(10.0).up(10.1)
    assert not tapped.left(10.1)
    assert tapped.showing(10.2), "a tap says what a hold would do"
    assert not tapped.showing(10.1 + SAID_SECONDS + 0.01), "and the hint goes"


def test_b_held_three_seconds_leaves():
    held = Leaving().down(10.0)
    assert HOLD_SECONDS == 3.0
    assert not held.left(10.5), "the overlay's half second is not enough here"
    assert not held.left(12.9)
    assert held.progress(11.5) == pytest.approx(0.5)
    assert held.left(13.0)
    assert held.showing(10.1), "the hold fills where the hint is"


def test_a_key_repeat_does_not_start_the_hold_over():
    held = Leaving().down(10.0).down(12.0)
    assert held.left(13.0), "timed from the first press, not the repeat"


def test_a_release_with_nothing_held_is_nothing():
    # B down on a game's menu closes it; its release lands on the grid.
    assert Leaving().up(5.0) == Leaving()
    assert not Leaving().showing(5.0)


# --- which way out a game leaves ---------------------------------------------


@pytest.mark.parametrize(("word", "way"), [("exit", EXIT), ("exit\n", EXIT), ("back", BACK), ("", BACK), ("??", BACK)])
def test_only_the_overlays_exit_leaves_gotg(word, way):
    # Nothing said is a game that quit on its own, or crashed: the grid again.
    assert after(word) == way


def test_the_word_is_read_once_the_overlay_lets_go(tmp_path):
    path = tmp_path / "leave"
    path.write_text("")
    holder = open(path, "r+", encoding="utf-8")  # noqa: SIM115
    fcntl.flock(holder, fcntl.LOCK_EX)

    def finish() -> None:
        time.sleep(0.3)
        holder.write("exit")
        holder.flush()
        holder.close()

    threading.Thread(target=finish).start()
    assert read_word(str(path), wait=5, poll=0.02) == "exit"


def test_a_missing_word_file_is_nothing_said(tmp_path):
    assert read_word(str(tmp_path / "none")) == ""


def test_an_overlay_that_never_lets_go_is_not_waited_on_for_ever(tmp_path):
    path = tmp_path / "leave"
    path.write_text("back")
    with open(path, encoding="utf-8") as holder:
        fcntl.flock(holder, fcntl.LOCK_EX)
        assert read_word(str(path), wait=0.2, poll=0.05) == "back"


# --- the client, spawned and waited on ---------------------------------------


def stand_in(tmp_path, body: str) -> str:
    script = tmp_path / "fake-gotg"
    script.write_text(f"#!/bin/sh\n{body}\n")
    script.chmod(0o755)
    return str(script)


@pytest.mark.parametrize(("said", "way"), [("exit", EXIT), ("back", BACK), (None, BACK)])
def test_the_client_is_waited_on_and_the_overlays_word_decides(tmp_path, monkeypatch, said, way):
    marker = tmp_path / "argv"
    say = f'printf {said} > "$GOTG_LEAVE"' if said else ":"
    monkeypatch.setenv("GOTG_BIN", stand_in(tmp_path, f'printf "%s\\n" "$@" > {marker}\n{say}'))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path))
    assert play_and_wait(game()) == way
    assert marker.read_text().split() == ["play", "n64/usa.zelda", "plain"]
    assert not list(tmp_path.glob("gotg-leave-*")), "the word's directory is tidied"


def test_the_client_leads_a_process_group_of_its_own(tmp_path, monkeypatch):
    # The overlay's last resort kills the game's group; the picker must not be in it.
    marker = tmp_path / "groups"
    monkeypatch.setenv("GOTG_BIN", stand_in(tmp_path, f"read -r _ _ _ _ g _ < /proc/$$/stat; echo $g $$ > {marker}"))
    play_and_wait(game())
    group, pid = marker.read_text().split()
    assert group == pid
    assert int(group) != os.getpgrp()


def test_a_missing_client_is_an_error_that_names_it(monkeypatch):
    monkeypatch.setenv("GOTG_BIN", "/nonexistent/gotg-does-not-exist")
    with pytest.raises(LaunchError, match="gotg-does-not-exist"):
        play_and_wait(game())


def test_a_session_ending_stops_the_game_and_leaves(tmp_path):
    """SIGTERM to the picker reaches the game's group, and the picker goes."""
    started = tmp_path / "started"
    stopped = tmp_path / "stopped"
    client = stand_in(tmp_path, f"trap 'touch {stopped}; exit 0' TERM\ntouch {started}\nwhile :; do sleep 0.05; done")
    script = (
        f"import sys; sys.path.insert(0, {str(SRC_UI)!r})\n"
        "from gotg_ui.catalog import Game\n"
        "from gotg_ui.launch import play_and_wait\n"
        "print(play_and_wait(Game(id='usa.zelda', platform='n64', title='t', handler='single_file')))\n"
    )
    picker = subprocess.Popen(
        [sys.executable, "-c", script],
        env={**os.environ, "GOTG_BIN": client},
        stdout=subprocess.PIPE,
        text=True,
    )
    deadline = time.monotonic() + 10
    while not started.exists() and time.monotonic() < deadline:
        time.sleep(0.05)
    picker.send_signal(signal.SIGTERM)
    out, _ = picker.communicate(timeout=10)
    assert out.strip() == EXIT
    assert stopped.exists()


def test_the_word_file_is_somewhere_private(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path))
    where = leaving.leave_dir()
    assert Path(where).parent == tmp_path
    assert os.stat(where).st_mode & 0o077 == 0


# --- a stream, spawned the same way ------------------------------------------


def test_a_stream_runs_stream_play_from_the_host_and_brings_back_its_last_line(tmp_path, monkeypatch):
    marker = tmp_path / "argv"
    body = f'printf "%s\\n" "$@" > {marker}\necho "pairing"\necho\necho "played n64/usa.zelda on desktop"\nexit 0'
    monkeypatch.setenv("GOTG_BIN", stand_in(tmp_path, body))
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path))
    assert run_and_wait(game(), "stream:desktop", "hack", "1.1") == (BACK, "played n64/usa.zelda on desktop")
    assert marker.read_text().split() == ["stream", "play", "desktop", "n64/usa.zelda", "hack", "--version", "1.1"]


def test_a_stream_that_says_nothing_brings_back_nothing_and_a_play_never_does(tmp_path, monkeypatch):
    monkeypatch.setenv("GOTG_BIN", stand_in(tmp_path, "exit 6"))
    assert run_and_wait(game(), "stream:desktop") == (BACK, None)
    monkeypatch.setenv("GOTG_BIN", stand_in(tmp_path, "echo hello"))
    assert run_and_wait(game()) == (BACK, None)
