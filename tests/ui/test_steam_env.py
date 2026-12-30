"""What the picker's environment holds before SDL starts."""

from __future__ import annotations

import importlib
import os


def test_steam_s_ignore_lists_are_kept(monkeypatch):
    # Steam Input mirrors these pads as its virtual gamepad; heard raw too, each press would step twice.
    import gotg_ui

    monkeypatch.setenv("SDL_GAMECONTROLLER_IGNORE_DEVICES", "0x28de/0x1304")
    importlib.reload(gotg_ui)
    assert os.environ["SDL_GAMECONTROLLER_IGNORE_DEVICES"] == "0x28de/0x1304"


def test_the_picker_turns_sdls_hidapi_off(monkeypatch):
    import gotg_ui

    monkeypatch.delenv("SDL_JOYSTICK_HIDAPI", raising=False)
    importlib.reload(gotg_ui)
    assert os.environ.get("SDL_JOYSTICK_HIDAPI") == "0"


def test_an_older_picker_s_daemon_latch_is_not_handed_to_games(monkeypatch):
    import gotg_ui

    monkeypatch.setenv("DANSTICK_SKIP_DAEMON_CHECK", "1")
    monkeypatch.setenv("DANSTICK_FOLLOW", "4242")
    importlib.reload(gotg_ui)
    assert "DANSTICK_SKIP_DAEMON_CHECK" not in os.environ
    assert "DANSTICK_FOLLOW" not in os.environ
