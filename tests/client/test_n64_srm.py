"""n64-srm.py: ares' N64 save files to mupen64plus-next's .srm and back."""

import importlib.util
import os
import struct

import pytest

HERE = os.path.dirname(__file__)
SCRIPT = os.environ.get("GOTG_N64_SRM", os.path.join(HERE, "../../src/client/env/emulators/n64-srm.py"))
spec = importlib.util.spec_from_file_location("n64_srm", SCRIPT)
srm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(srm)


@pytest.fixture
def saves(tmp_path):
    d = tmp_path / "Nintendo 64"
    d.mkdir()
    return d


def test_a_16kbit_eeprom_lands_first_and_comes_back_byte_for_byte(saves, tmp_path):
    eeprom = os.urandom(2048)
    (saves / "mario-party-3-combo.eeprom").write_bytes(eeprom)
    out = tmp_path / "mario-party-3-combo.srm"
    srm.pack(str(saves), "mario-party-3-combo", str(out))
    data = out.read_bytes()
    assert len(data) == srm.SIZE == 0x48800
    assert data[:2048] == eeprom
    (saves / "mario-party-3-combo.eeprom").unlink()
    (saves / "mario-party-3-combo.eeprom").write_bytes(b"\0" * 2048)
    srm.unpack(str(saves), "mario-party-3-combo", str(out))
    assert (saves / "mario-party-3-combo.eeprom").read_bytes() == eeprom


def test_a_4kbit_eeprom_keeps_its_size(saves, tmp_path):
    eeprom = os.urandom(512)
    (saves / "mp1.eeprom").write_bytes(eeprom)
    out = tmp_path / "mp1.srm"
    srm.pack(str(saves), "mp1", str(out))
    assert out.read_bytes()[512:2048] == b"\xff" * 1536
    srm.unpack(str(saves), "mp1", str(out))
    assert (saves / "mp1.eeprom").read_bytes() == eeprom


def test_sram_and_flash_are_little_endian_words_in_the_srm(saves, tmp_path):
    (saves / "g.ram").write_bytes(bytes([1, 2, 3, 4]) * (srm.SRAM // 4))
    (saves / "g.flash").write_bytes(bytes([5, 6, 7, 8]) * (srm.FLASH // 4))
    out = tmp_path / "g.srm"
    srm.pack(str(saves), "g", str(out))
    data = out.read_bytes()
    assert data[srm.OFF_SRAM : srm.OFF_SRAM + 4] == bytes([4, 3, 2, 1])
    assert data[srm.OFF_FLASH : srm.OFF_FLASH + 4] == bytes([8, 7, 6, 5])
    srm.unpack(str(saves), "g", str(out))
    assert (saves / "g.ram").read_bytes()[:4] == bytes([1, 2, 3, 4])


def test_a_save_first_written_under_retroarch_reaches_ares_names(saves, tmp_path):
    data = bytearray(srm.blank())
    data[:512] = b"\x42" * 512
    out = tmp_path / "new.srm"
    out.write_bytes(bytes(data))
    srm.unpack(str(saves), "new", str(out))
    assert (saves / "new.eeprom").read_bytes() == b"\x42" * 512
    assert not (saves / "new.ram").exists(), "a blank SRAM became a file"
    assert not (saves / "new.pak").exists(), "a pak nobody wrote a note to became a file"


def test_blank_paks_are_formatted_as_the_core_formats_them():
    pak = srm.blank_mempak()
    head = pak[32:60]
    total = sum(struct.unpack(">14H", head)) & 0xFFFF
    assert struct.unpack(">HH", pak[60:64]) == (total, (0xFFF2 - total) & 0xFFFF)
    assert pak[32:64] == pak[96:128] == pak[128:160] == pak[192:224]
    assert pak[256:512] == pak[512:768]
    assert pak[256 + 1] == sum(pak[256 + 10 : 512]) & 0xFF


def test_packing_again_keeps_the_paks_the_srm_already_had(saves, tmp_path):
    (saves / "g.eeprom").write_bytes(b"\1" * 512)
    out = tmp_path / "g.srm"
    srm.pack(str(saves), "g", str(out))
    first = out.read_bytes()[srm.OFF_PAK : srm.OFF_SRAM]
    srm.pack(str(saves), "g", str(out))
    assert out.read_bytes()[srm.OFF_PAK : srm.OFF_SRAM] == first


def test_a_game_with_no_ares_save_gets_no_srm(saves, tmp_path):
    out = tmp_path / "none.srm"
    srm.pack(str(saves), "none", str(out))
    assert not out.exists()
