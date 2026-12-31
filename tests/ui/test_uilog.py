"""Property under test: what a picker started from dmenu has to say lands in gotg-ui.log, once."""

from __future__ import annotations

from gotg_ui import uilog


def test_a_line_is_stamped_into_the_log_under_the_state_dir(tmp_path, monkeypatch, capsys):
    monkeypatch.setenv("GOTG_STATE_DIR", str(tmp_path))
    uilog.say("gotg-ui: could not restart into /nix/store/b: boom")
    assert uilog.path() == tmp_path / "logs" / "gotg-ui.log"
    logged = uilog.path().read_text().splitlines()
    assert len(logged) == 1 and logged[0].endswith(": gotg-ui: could not restart into /nix/store/b: boom")
    assert capsys.readouterr().err.strip() == logged[0]


def test_stderr_that_already_is_the_log_gets_the_line_once(tmp_path, monkeypatch):
    where = tmp_path / "gotg-ui.log"
    monkeypatch.setattr(uilog, "_stderr_is", lambda path: True)
    uilog.say("once", where)
    assert not where.exists()  # stderr carried it


def test_an_unwritable_log_never_raises(tmp_path):
    blocked = tmp_path / "file"
    blocked.write_text("")
    uilog.say("still fine", blocked / "logs" / "gotg-ui.log")
