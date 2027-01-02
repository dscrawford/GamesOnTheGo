"""extract.py against containers test_switch_content builds, with a stand-in hactool."""

from __future__ import annotations

import json
import os
import sys
from pathlib import Path

import pytest

pytest.importorskip("cryptography")
sys.path.insert(0, str(Path(__file__).resolve().parent))
sys.path.insert(0, str(Path(__file__).resolve().parent.parent.parent / "src" / "client" / "env" / "switch"))
sys.path.insert(0, os.getcwd())
import extract  # noqa: E402
from test_switch_content import _nca, _pfs0, base_ncas, content, dlc_ncas, keys, patch_ncas  # noqa: E402, F401

RIGHTS = bytes(range(0xA0, 0xB0))
TITLE_KEY = bytes(range(0xC0, 0xD0))


def ticket() -> bytes:
    tik = bytearray(0x2C0)
    tik[extract.TICKET_TITLE_KEY : extract.TICKET_TITLE_KEY + 0x10] = TITLE_KEY
    tik[extract.TICKET_RIGHTS_ID : extract.TICKET_RIGHTS_ID + 0x10] = RIGHTS
    return bytes(tik)


@pytest.fixture
def fake_hactool(tmp_path):
    """Logs its argv, the NCA it was given and the title keys; makes the dirs it is asked for."""
    log = tmp_path / "hactool.log"
    script = tmp_path / "hactool"
    script.write_text(
        f"""#!{sys.executable}
import json, os, sys
args = sys.argv[1:]
nca = open(args[-1], "rb").read()
keys = open(os.environ["MNG_TITLE_KEYS"]).read()
with open({str(log)!r}, "a") as f:
    f.write(json.dumps({{"args": args, "size": len(nca), "titlekeys": keys}}) + "\\n")
for a in args:
    if a.startswith(("--exefsdir=", "--romfsdir=")):
        os.makedirs(a.split("=", 1)[1], exist_ok=True)
"""
    )
    script.chmod(0o755)
    return script, log


def runs(log: Path) -> list[dict]:
    return [json.loads(line) for line in log.read_text().splitlines()]


def write_nsp(path: Path, files: list[tuple[str, bytes]]) -> Path:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(_pfs0(files))
    return path


def install(tmp_path) -> Path:
    root = tmp_path / "world.zelda"
    write_nsp(root / "world.zelda.nsp", base_ncas() + dlc_ncas(1) + dlc_ncas(2) + [("t.tik", ticket())])
    write_nsp(root / "extras" / "update_1.6.0" / "u.nsp", patch_ncas(786432))
    write_nsp(root / "extras" / "update_1.9.0" / "u.nsp", patch_ncas(1114112))
    return root


def prod_keys(tmp_path) -> Path:
    path = tmp_path / "prod.keys"
    from test_switch_content import HEADER_KEY, KAEK

    path.write_text(f"header_key = {HEADER_KEY.hex()}\nkey_area_key_application_02 = {KAEK.hex()}\n")
    return path


def test_the_update_asked_for_is_merged_over_the_base_and_each_dlc_is_its_own_aoc(tmp_path, fake_hactool):
    binary, log = fake_hactool
    out = tmp_path / "dump"
    extract.extract(install(tmp_path), prod_keys(tmp_path), str(binary), 1114112, out)

    merge, aoc1, aoc2 = runs(log)
    assert any(a.startswith("--basenca=") for a in merge["args"])
    assert f"--exefsdir={out / 'exefs'}" in merge["args"]
    assert f"--romfsdir={out / 'romfs'}" in merge["args"]
    assert merge["size"] == len(patch_ncas(1114112)[0][1])
    assert f"{RIGHTS.hex()} = {TITLE_KEY.hex()}" in merge["titlekeys"]
    assert f"--romfsdir={out / 'aoc1'}" in aoc1["args"]
    assert f"--romfsdir={out / 'aoc2'}" in aoc2["args"]
    # The NCA copies and the title keys go with the temp dir.
    assert sorted(p.name for p in out.iterdir()) == ["aoc1", "aoc2", "exefs", "romfs"]


def test_a_missing_update_names_the_ones_there(tmp_path, fake_hactool, capsys):
    binary, log = fake_hactool
    code = extract.main(
        [
            "--keys",
            str(prod_keys(tmp_path)),
            "--hactool",
            str(binary),
            "--version",
            "1",
            "--out",
            str(tmp_path / "dump"),
            str(install(tmp_path)),
        ]
    )
    assert code == 1
    assert "no update v1 for 0100f2c0115b6000 (have v786432, v1114112)" in capsys.readouterr().err
    assert not log.exists()


def test_no_base_program_is_an_error(tmp_path, fake_hactool):
    binary, _ = fake_hactool
    root = tmp_path / "world.zelda"
    write_nsp(root / "extras" / "u.nsp", patch_ncas(1114112))
    with pytest.raises(content.ContentError, match="no base program"):
        extract.extract(root, prod_keys(tmp_path), str(binary), 1114112, tmp_path / "dump")
