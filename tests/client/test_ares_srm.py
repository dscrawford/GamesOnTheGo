"""ares-srm.py: ares' cartridge save files to a libretro core's .srm and back."""

import importlib.util
import os

import pytest

HERE = os.path.dirname(__file__)
SCRIPT = os.environ.get("GOTG_ARES_SRM", os.path.join(HERE, "../../src/client/env/emulators/ares-srm.py"))
spec = importlib.util.spec_from_file_location("ares_srm", SCRIPT)
srm = importlib.util.module_from_spec(spec)
spec.loader.exec_module(srm)


@pytest.fixture
def where(tmp_path):
    saves = tmp_path / "saves"
    saves.mkdir()
    return saves, tmp_path / "ra" / "game.srm", tmp_path / "kept"


def run(mode, fmt, where, rom):
    saves, out, kept = where
    getattr(srm, mode)(fmt, str(saves), str(rom), str(out), str(kept))


def md_rom(path, start, end):
    head = bytearray(0x200)
    head[0x1B0:0x1B2] = b"RA"
    head[0x1B4:0x1B8] = start.to_bytes(4, "big")
    head[0x1B8:0x1BC] = end.to_bytes(4, "big")
    path.write_bytes(bytes(head))
    return path


@pytest.mark.parametrize(("fmt", "suffix"), [("raw", ".ram"), ("gba", ".flash"), ("gba", ".eeprom"), ("card", ".card")])
def test_a_raw_save_goes_over_as_it_is_and_a_written_one_comes_back(where, tmp_path, fmt, suffix):
    saves, out, kept = where
    before, after = os.urandom(8192), os.urandom(8192)
    (saves / f"game{suffix}").write_bytes(before)
    run("pack", fmt, where, tmp_path / "game.rom")
    assert out.read_bytes() == before
    out.write_bytes(after)
    run("unpack", fmt, where, tmp_path / "game.rom")
    assert (saves / f"game{suffix}").read_bytes() == after
    assert [p.read_bytes() for p in kept.iterdir()] == [before]


def test_an_unpack_after_no_write_touches_nothing(where, tmp_path):
    saves, out, kept = where
    (saves / "game.ram").write_bytes(b"\x01" * 32)
    run("pack", "raw", where, tmp_path / "game.sfc")
    mtime = os.path.getmtime(saves / "game.ram")
    run("unpack", "raw", where, tmp_path / "game.sfc")
    assert os.path.getmtime(saves / "game.ram") == mtime
    assert not kept.exists()


def test_a_first_save_made_under_retroarch_lands_as_ares_names_it(where, tmp_path):
    saves, out, _ = where
    out.parent.mkdir()
    out.write_bytes(os.urandom(0x10000))
    run("unpack", "gba", where, tmp_path / "game.gba")
    assert (saves / "game.flash").read_bytes() == out.read_bytes()


def test_a_blank_srm_writes_no_save(where, tmp_path):
    saves, out, _ = where
    out.parent.mkdir()
    out.write_bytes(b"\xff" * 0x8000)
    run("unpack", "raw", where, tmp_path / "game.nes")
    assert not list(saves.iterdir())


def test_an_srm_left_by_an_exit_cut_short_wins_over_the_older_ares_file(where, tmp_path):
    saves, out, _ = where
    (saves / "game.ram").write_bytes(b"\x01" * 64)
    run("pack", "raw", where, tmp_path / "game.gb")
    out.write_bytes(b"\x02" * 64)
    run("pack", "raw", where, tmp_path / "game.gb")
    assert (saves / "game.ram").read_bytes() == b"\x02" * 64
    assert out.read_bytes() == b"\x02" * 64


@pytest.mark.parametrize(
    ("start", "end", "lane", "size"),
    [(0x200001, 0x203FFF, 1, 0x2000), (0x200000, 0x203FFE, 0, 0x2000), (0x200000, 0x203FFF, None, 0x4000)],
)
def test_md_sram_sits_where_genesis_plus_gx_reads_it(where, tmp_path, start, end, lane, size):
    saves, out, _ = where
    rom = md_rom(tmp_path / "game.md", start, end)
    before = os.urandom(size)
    (saves / "game.ram").write_bytes(before)
    run("pack", "md", where, rom)
    window = out.read_bytes()
    assert len(window) == 0x10000
    if lane is None:
        assert window[:size] == before
    else:
        assert window[lane : 2 * size : 2] == before
        assert window[1 - lane : 2 * size : 2] == b"\xff" * size
    # Genesis Plus GX writes the window trimmed to its last byte that is not 0xff.
    after = bytearray(window)
    after[lane or 0] ^= 0xFF
    out.write_bytes(bytes(after).rstrip(b"\xff"))
    run("unpack", "md", where, rom)
    back = (saves / "game.ram").read_bytes()
    assert len(back) == size
    assert back[0] == before[0] ^ 0xFF and back[1:] == before[1:]


def test_md_with_no_header_is_byte_wide_on_odd_addresses(tmp_path):
    rom = tmp_path / "game.md"
    rom.write_bytes(b"\0" * 0x200)
    assert srm.md_layout(str(rom)) == ("lower", 0x0000, 0x2000)


WEB = "env-web-gba-jpn_mother_3-english"


def web_in(fmt, saves, rom, tmp_path, attr=WEB):
    srm.web_in(fmt, str(saves), str(rom), str(tmp_path / "kept"), str(tmp_path / "web"), attr)


def browser(tmp_path, data, bundle_hash="h1", at="2026-12-26T12:00:00Z", attr=WEB):
    web = tmp_path / "web"
    web.mkdir(exist_ok=True)
    (web / f"{attr}.srm").write_bytes(data)
    (web / f"{attr}.head.json").write_text(f'{{"hash": "{bundle_hash}", "written_at": "{at}"}}')


def test_a_browser_save_seen_once_is_not_taken_again(where, tmp_path):
    saves, _, _ = where
    rom = tmp_path / "mother3.gba"
    browser(tmp_path, os.urandom(65536))
    web_in("gba", saves, rom, tmp_path)
    played = os.urandom(65536)
    (saves / "mother3.flash").write_bytes(played)
    web_in("gba", saves, rom, tmp_path)
    assert (saves / "mother3.flash").read_bytes() == played


def test_a_blank_browser_save_never_replaces_one_here(where, tmp_path):
    saves, _, _ = where
    here = os.urandom(65536)
    (saves / "mother3.flash").write_bytes(here)
    browser(tmp_path, b"\xff" * 65536, at="2099-01-01T00:00:00Z")
    web_in("gba", saves, tmp_path / "mother3.gba", tmp_path)
    assert (saves / "mother3.flash").read_bytes() == here


def test_web_out_sends_only_what_moved_since_they_agreed(where, tmp_path):
    saves, _, _ = where
    rom, out, web = tmp_path / "mother3.gba", tmp_path / "out.srm", str(tmp_path / "web")
    web_in("gba", saves, rom, tmp_path)
    assert srm.web_out(web, WEB, str(out)) == 1
    (saves / "mother3.flash").write_bytes(os.urandom(65536))
    assert srm.web_out(web, WEB, str(out)) == 0
    assert out.read_bytes() == (saves / "mother3.flash").read_bytes()
    srm.web_pushed(web, WEB, srm._digest(out.read_bytes()), "h2")
    assert srm.web_out(web, WEB, str(out)) == 3


def test_a_genesis_browser_save_goes_through_the_md_window(where, tmp_path):
    saves, _, _ = where
    attr = "env-web-genesis-usa_phantasy_star_iv"
    rom = md_rom(tmp_path / "ps4.md", 0x200001, 0x203FFF)
    packed = os.urandom(0x2000)
    window = srm.to_srm("md", ".ram", packed, str(rom))
    browser(tmp_path, window, attr=attr)
    web_in("md", saves, rom, tmp_path, attr=attr)
    assert (saves / "ps4.ram").read_bytes() == packed
    out = tmp_path / "out.srm"
    (saves / "ps4.ram").write_bytes(os.urandom(0x2000))
    assert srm.web_out(str(tmp_path / "web"), attr, str(out)) == 0
    assert srm.from_srm("md", ".ram", out.read_bytes(), str(rom), None) == (saves / "ps4.ram").read_bytes()


def test_a_name_that_is_not_a_browser_save_is_refused(tmp_path):
    with pytest.raises(SystemExit):
        srm.web_out(str(tmp_path), "../../etc/passwd", str(tmp_path / "out"))
