"""Property under test: while one picker holds the lock a second is refused,
and the lock goes with the process that held it."""

from __future__ import annotations

import os
import subprocess
import sys

from gotg_ui import alone


def test_a_second_claim_is_refused_while_the_first_holds_it(tmp_path):
    where = tmp_path / "picker.lock"
    first = alone.claim(where)
    assert first is not None
    assert alone.claim(where) is None
    assert alone.holder(where) == os.getpid()
    os.close(first)
    again = alone.claim(where)
    assert again is not None
    os.close(again)


def test_a_picker_that_died_leaves_the_lock_free(tmp_path):
    where = tmp_path / "picker.lock"
    held = "import fcntl, os, sys; fd = os.open(sys.argv[1], os.O_RDWR | os.O_CREAT); fcntl.flock(fd, fcntl.LOCK_EX)"
    subprocess.run([sys.executable, "-c", held, str(where)], check=True)
    fd = alone.claim(where)
    assert fd is not None
    os.close(fd)


def test_a_child_does_not_inherit_the_lock(tmp_path):
    where = tmp_path / "picker.lock"
    fd = alone.claim(where)
    assert not os.get_inheritable(fd)
    os.close(fd)


def test_the_lock_is_in_the_runtime_dir_when_there_is_one(tmp_path, monkeypatch):
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path))
    assert alone.lock_path() == tmp_path / "gotg-picker.lock"
    monkeypatch.setenv("XDG_RUNTIME_DIR", str(tmp_path / "missing"))
    monkeypatch.setenv("GOTG_STATE_DIR", str(tmp_path / "state"))
    assert alone.lock_path() == tmp_path / "state" / "gotg-picker.lock"
