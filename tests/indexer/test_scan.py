"""The archive probe, with unrar stood in for."""

import subprocess

import gotg.indexer.scan as scan


def test_a_volume_lists_only_its_own_files_so_every_rar_is_asked(tmp_path, monkeypatch):
    for name in ("2.rar", "1.rar", "notes.txt"):
        (tmp_path / name).write_bytes(b"x")
    listing = {"1.rar": "tree/big.rpf\n", "2.rar": "tree/big.rpf\ntree/game_scarlett_master.exe\n"}
    asked = []

    def fake_run(argv, **_):
        asked.append(argv[-1].rsplit("/", 1)[-1])
        return subprocess.CompletedProcess(argv, 0, stdout=listing[asked[-1]], stderr="")

    monkeypatch.setattr(scan.shutil, "which", lambda name: "/bin/unrar")
    monkeypatch.setattr(scan.subprocess, "run", fake_run)

    assert scan.list_archive(tmp_path) == ("tree/big.rpf", "tree/game_scarlett_master.exe")
    assert asked == ["1.rar", "2.rar"]


def test_a_rar_that_cannot_be_listed_does_not_hide_the_others(tmp_path, monkeypatch):
    for name in ("1.rar", "2.rar"):
        (tmp_path / name).write_bytes(b"x")

    def fake_run(argv, **_):
        if argv[-1].endswith("1.rar"):
            return subprocess.CompletedProcess(argv, 3, stdout="", stderr="broken")
        return subprocess.CompletedProcess(argv, 0, stdout="game.nsp\n", stderr="")

    monkeypatch.setattr(scan.shutil, "which", lambda name: "/bin/unrar")
    monkeypatch.setattr(scan.subprocess, "run", fake_run)

    assert scan.list_archive(tmp_path) == ("game.nsp",)


def test_a_listing_that_hangs_stops_the_asking(tmp_path, monkeypatch):
    for name in ("1.rar", "2.rar", "3.rar"):
        (tmp_path / name).write_bytes(b"x")
    asked = []

    def fake_run(argv, **kwargs):
        asked.append(argv[-1].rsplit("/", 1)[-1])
        if len(asked) == 2:
            raise subprocess.TimeoutExpired(argv, kwargs["timeout"])
        return subprocess.CompletedProcess(argv, 0, stdout="game.nsp\n", stderr="")

    monkeypatch.setattr(scan.shutil, "which", lambda name: "/bin/unrar")
    monkeypatch.setattr(scan.subprocess, "run", fake_run)

    assert scan.list_archive(tmp_path) == ("game.nsp",)
    assert asked == ["1.rar", "2.rar"]
