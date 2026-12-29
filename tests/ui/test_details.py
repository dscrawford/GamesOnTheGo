"""The details band: version parsing, platform names, and which build runs a game."""

from __future__ import annotations

import json
import re
from pathlib import Path

import pytest

from gotg_ui import catalog, details
from gotg_ui.catalog import Game

ENV = Path(__file__).resolve().parents[2] / "src" / "client" / "env"


@pytest.fixture(autouse=True)
def _no_built_envs(monkeypatch, tmp_path):
    # emulate_for looks for built environments under the state dir; none here.
    monkeypatch.setenv("GOTG_STATE_DIR", str(tmp_path / "state"))


def game(id_, platform="n64", files=(), size=None, handler="single_file"):
    return Game(id=id_, platform=platform, title="T", handler=handler, files=tuple(files), size_bytes=size)


@pytest.mark.parametrize(
    ("id_", "files", "want"),
    [
        ("usa.banjo_kazooie", ["usa.banjo_kazooie.z64"], "original release"),
        ("usa.banjo_kazooie_rev1", ["usa.banjo_kazooie_rev1.zip"], "Rev 1"),
        ("usa.ff_rev2", [], "Rev 2"),
        ("jpn.x_reva", [], "Rev A"),
        ("usa.tekken_tag_tournament_v2_00", [], "v2.00"),
        ("usa.crash_bandicoot_the_wrath_of_cortex_v1_01", [], "v1.01"),
        ("usa.x_v3", [], "v3"),
        # Titles, not revisions.
        ("usa.pokemon_revenge", [], "original release"),
        ("usa.x_revolution", [], "original release"),
        # The file's own tag wins over the id.
        ("eur.fifa_12", ["FIFA 12 (Europe) (De,Es,It) (Rev 1).zip"], "Rev 1"),
        ("usa.x", ["X (USA) (v2.00).zip"], "v2.00"),
    ],
)
def test_the_version_comes_from_the_file_tag_then_the_id_suffix(id_, files, want):
    assert details.version_of(game(id_, files=files)) == want


def test_a_platform_is_named_in_full_and_an_unknown_one_as_itself():
    assert details.platform_name("n64") == "Nintendo 64"
    assert details.platform_name("ps2") == "PlayStation 2"
    assert details.platform_name("dreamcast") == "dreamcast"
    assert details.region_name("eur") == "Europe"
    assert details.region_name("kor") == "KOR"


def test_every_platform_with_an_env_file_has_a_name_and_an_emulator_its_header_names():
    platforms = {p.stem for p in ENV.glob("*.nix") if (ENV / "games").exists()} - {"default", "foreign-gl"}
    assert platforms, "the env files are beside the tests"
    for platform in platforms:
        assert platform in details.PLATFORMS, platform
        header = (ENV / f"{platform}.nix").read_text().splitlines()[0].casefold()
        for word in re.findall(r"[\w-]+", details.EMULATORS[platform]):
            assert word.casefold() in header, f"{platform}: {word!r} not in {header!r}"


@pytest.mark.parametrize(
    ("line", "want"),
    [
        ("# Banjo-Kazooie on Banjo: Recompiled, the N64Recomp/RT64 static recompilation, in", "Banjo: Recompiled"),
        ("# Donkey Kong 64 — Rekongpiled, the N64Recomp/RT64 static recompilation, in", "Rekongpiled"),
        ("# Ocarina of Time — Ship of Harkinian. Not emulation: a native port built from", "Ship of Harkinian"),
        ("# Animal Crossing on Nookery 1.0 (native, reads the RVZ). 1.0 writes a GCI", "Nookery 1.0"),
        ("# ICO (USA, SCUS-97113) on ico-pc, the native port off the ico decomp, not PCSX2.", "ico-pc"),
        ("# Snowboard Kids 2 — the N64Recomp/RT64 static recompilation, in place of", None),
        ("# Mario Party Trinity: Recompiled -- Mario Party 1, 2 and 3 as one game. A composite", None),
        ("{ helpers, ... }:", None),
    ],
)
def test_a_port_is_named_from_its_env_files_first_line(line, want):
    assert details.port_name(line + "\nhelpers.recompPort {}\n") == want


def test_banjo_usa_1_0_runs_on_the_native_port_and_rev_1_on_the_emulator():
    native = details.build_of(game("usa.banjo_kazooie"), ENV)
    assert native == details.Build(True, "Banjo: Recompiled", True, ())
    assert details.build_text(native) == "native port, Banjo: Recompiled"

    emulated = details.build_of(game("usa.banjo_kazooie_rev1"), ENV)
    assert emulated == details.Build(False, "RetroArch (mupen64plus-next)", False, ())
    assert details.build_text(emulated) == "emulator, RetroArch (mupen64plus-next)"


def test_the_other_builds_are_the_mods_rows_with_native_ports_marked():
    sm64 = details.build_of(game("usa.super_mario_64"), ENV)
    assert not sm64.native
    assert sm64.others == ("native", "native splitscreen")
    ico = details.build_of(game("usa.ico", platform="ps2"), ENV)
    assert ico.others == ("pc (native)",)
    assert details.build_text(ico) == "emulator, PCSX2  ·  also: pc (native)"


def test_a_whole_environment_port_and_its_variants_from_files(tmp_path):
    games = tmp_path / "games" / "gamecube"
    games.mkdir(parents=True)
    (tmp_path / "gamecube.nix").write_text("# GameCube — dolphin\n")
    (games / "usa.x.nix").write_text("# X on Xport, the native port\n{ }: {\n  nativePort = true;\n}\n")
    (games / "usa.x.2p.nix").write_text("{ }: { }\n")
    (games / "usa.y.nix").write_text("# Y — the GameCube base, with settings of its own.\n{ }: { }\n")
    (games / "usa.y.hd.pc.nix").write_text("")
    (games / "usa.y.json").write_text(json.dumps({"names": {"hd": "remaster"}}))
    (games / "usa.y.hd.nix").write_text("# Y on Ypc, the native port\nhelpers.ypcPort { }\n")

    x = details.build_of(game("usa.x", platform="gamecube"), tmp_path)
    assert x == details.Build(True, "Xport", True, ("splitscreen",))
    y = details.build_of(game("usa.y", platform="gamecube"), tmp_path)
    assert y == details.Build(False, "Dolphin", True, ("remaster (native)",))
    assert details.build_text(y) == "emulator, Dolphin with settings of its own  ·  also: remaster (native)"


def test_no_env_files_beside_the_picker_says_nothing_about_the_build(monkeypatch):
    for key in ("GOTG_UI_ENV", "GOTG_ENV_DIR", "GOTG_ROOT"):
        monkeypatch.delenv(key, raising=False)
    assert details.build_of(game("usa.banjo_kazooie")) is None
    assert details.build_text(None) is None


@pytest.mark.parametrize(
    ("size", "want"),
    [(None, None), (512, "512 B"), (16777216, "16.0 MiB"), (16348377, "15.6 MiB"), (17 << 30, "17.0 GiB")],
)
def test_a_download_size_reads_in_binary_units(size, want):
    assert details.size_text(size) == want


def test_the_two_banjo_tiles_read_differently():
    usa = details.lines_for(game("usa.banjo_kazooie", files=["usa.banjo_kazooie.z64"], size=16777216), True, where=ENV)
    rev1 = details.lines_for(game("usa.banjo_kazooie_rev1", files=["x.zip"], size=16348377), False, where=ENV)
    assert usa == (
        "Nintendo 64  ·  USA  ·  original release  ·  n64/usa.banjo_kazooie",
        "native port, Banjo: Recompiled  ·  installed  ·  16.0 MiB download",
    )
    assert rev1 == (
        "Nintendo 64  ·  USA  ·  Rev 1  ·  n64/usa.banjo_kazooie_rev1",
        "emulator, RetroArch (mupen64plus-next)  ·  not installed  ·  15.6 MiB download",
    )


def test_an_update_waiting_is_said_and_no_game_has_no_lines():
    _, second = details.lines_for(game("usa.banjo_kazooie_rev1"), True, outdated=True, where=ENV)
    assert "installed, update available" in second
    assert "download" not in second, "no size in the row, none said"
    assert details.lines(None, False) == ()


def test_the_catalog_keeps_each_games_files_and_total_size(tmp_path):
    rows = [
        {"id": "usa.a", "platform": "n64", "title": "A", "files": [
            {"name": "a.z64", "size_bytes": 10}, {"name": "a.2", "size_bytes": 5}]},
        {"id": "usa.b", "platform": "n64", "title": "B", "files": [{"name": "b.zip"}]},
        {"id": "usa.c", "platform": "n64", "title": "C"},
    ]
    path = tmp_path / "manifest.json"
    path.write_text(json.dumps({"version": catalog.CATALOG_VERSION, "games": rows}))
    a, b, c = catalog.load(path)
    assert (a.files, a.size_bytes) == (("a.z64", "a.2"), 15)
    assert (b.files, b.size_bytes) == (("b.zip",), None)
    assert (c.files, c.size_bytes) == ((), None)
