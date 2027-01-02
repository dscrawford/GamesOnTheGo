"""The other ways one game can be run, read off the client's env files.

A variant is a file rather than a catalog row, so the only thing to get right
is which files count — and the rule has to be the client's, or the menu offers
a row `gotg play` will refuse.
"""

from __future__ import annotations

import json

import pytest

from gotg_ui.catalog import Game
from gotg_ui.variants import disabled_for, env_dir, listed, plain_and_default, variants_for


def game(id="usa.zelda", platform="n64"):
    return Game(id=id, platform=platform, title="A Game", handler="single_file")


def client_saying(tmp_path, monkeypatch, *disabled):
    """A stand-in `gotg complete disabled`, naming the mods it rules out."""
    log = tmp_path / "argv"
    script = tmp_path / "gotg"
    lines = "".join(f"echo {name}\n" for name in disabled)
    script.write_text(f"#!/bin/sh\nprintf '%s\\n' \"$*\" >>{log}\n{lines}")
    script.chmod(0o755)
    monkeypatch.setenv("GOTG_BIN", str(script))
    return log


@pytest.fixture
def env(tmp_path, monkeypatch):
    monkeypatch.delenv("GOTG_ENV_DIR", raising=False)
    monkeypatch.delenv("GOTG_ROOT", raising=False)
    monkeypatch.setenv("GOTG_UI_ENV", str(tmp_path))
    # A client that rules nothing out, so the tests below are about the files.
    client_saying(tmp_path, monkeypatch)
    (tmp_path / "games" / "n64").mkdir(parents=True)
    return tmp_path / "games" / "n64"


def test_a_game_with_no_variants_has_none(env):
    (env / "usa.zelda.nix").touch()
    assert variants_for(game()) == ()


def test_variants_are_the_second_component_of_the_file_name(env):
    for name in ("usa.zelda.rando.nix", "usa.zelda.hd.nix", "usa.zelda.nix"):
        (env / name).touch()
    assert variants_for(game()) == ("hd", "rando")


def test_a_hidden_variant_is_not_listed(env):
    for name in ("usa.zelda.rando.nix", "usa.zelda.larp.nix"):
        (env / name).touch()
    (env / "usa.zelda.json").write_text(json.dumps({"plain_runs": False, "hidden_variants": ["larp", 3]}))
    assert variants_for(game()) == ("rando",)
    assert plain_and_default(game(), variants_for(game())) == (False, "rando")


def test_a_game_whose_only_variant_is_hidden_has_none_to_offer(env):
    (env / "usa.zelda.larp.nix").touch()
    (env / "usa.zelda.json").write_text(json.dumps({"hidden_variants": ["larp"]}))
    assert listed(game()) == ((), False)


def test_another_game_is_not_this_game(env):
    # A prefix match would make usa.zelda_2's variants show up under usa.zelda.
    (env / "usa.zelda_2.rando.nix").touch()
    (env / "usa.zelda.rando.nix").touch()
    assert variants_for(game()) == ("rando",)


def test_a_name_the_client_would_refuse_is_not_offered(env):
    # env.sh accepts ^[a-z0-9][a-z0-9_-]*$ and nothing else; a row that cannot
    # be played is worse than no row.
    for name in ("usa.zelda.two.dots.nix", "usa.zelda.Caps.nix", "usa.zelda.-leading.nix", "usa.zelda.ok.nix"):
        (env / name).touch()
    assert variants_for(game()) == ("ok",)


def test_a_platform_with_no_directory_is_quiet(env):
    assert variants_for(game(platform="dreamcast")) == ()


def test_no_client_beside_us_means_no_variants(monkeypatch):
    # The picker run from a checkout: the grid still draws, the menu is what it
    # always was.
    for key in ("GOTG_UI_ENV", "GOTG_ENV_DIR", "GOTG_ROOT"):
        monkeypatch.delenv(key, raising=False)
    assert env_dir() is None
    assert variants_for(game()) == ()


def test_the_client_wrapper_names_the_directory(tmp_path, monkeypatch):
    monkeypatch.delenv("GOTG_UI_ENV", raising=False)
    monkeypatch.delenv("GOTG_ENV_DIR", raising=False)
    monkeypatch.setenv("GOTG_ROOT", str(tmp_path))
    assert env_dir() == tmp_path / "env"


# --- and the ones no version installed here can run -------------------------


def test_a_mod_the_client_rules_out_is_not_offered(env, tmp_path, monkeypatch):
    # UltraCam on Tears of the Kingdom 1.4.3: the mod patches nothing it
    # recognises and the game dies a minute in, so there is no launch behind
    # the row and the row goes.
    for name in ("usa.zelda.rando.nix", "usa.zelda.ultracam.nix"):
        (env / name).touch()
    client_saying(tmp_path, monkeypatch, "ultracam")
    assert variants_for(game()) == ("rando",)


def test_the_client_is_asked_about_the_game_it_is_drawing(env, tmp_path, monkeypatch):
    (env / "usa.zelda.rando.nix").touch()
    log = client_saying(tmp_path, monkeypatch)
    variants_for(game())
    assert log.read_text().strip() == "complete disabled n64/usa.zelda"


def test_a_game_with_no_variants_never_asks(env, tmp_path, monkeypatch):
    # Which is nearly every game: a subprocess per menu open, for a list that
    # can only be empty, is a cost with nothing on the other side.
    log = client_saying(tmp_path, monkeypatch)
    assert variants_for(game()) == ()
    assert not log.exists()


def test_a_client_that_cannot_answer_rules_nothing_out(env, monkeypatch, tmp_path):
    # Hiding a working mod because a subprocess failed is the worse half of
    # the trade: the launch still refuses in words.
    (env / "usa.zelda.rando.nix").touch()
    monkeypatch.setenv("GOTG_BIN", str(tmp_path / "not-here"))
    assert disabled_for(game()) == frozenset()
    assert variants_for(game()) == ("rando",)


def ported(tmp_path, monkeypatch, id="usa.zelda", platform="n64"):
    """A built environment that says it replaces the platform's emulator."""
    roots = tmp_path / "roots"
    marker = roots / f"env-{platform}-{id.replace('.', '_')}" / "share" / "gotg"
    marker.mkdir(parents=True, exist_ok=True)
    (marker / "native-port").touch()
    monkeypatch.setenv("GOTG_ROOTS_DIR", str(roots))
    return roots


def ported_from_library(tmp_path, monkeypatch, id="usa.zelda", platform="n64"):
    """The same environment, built as a game from a library: a root under
    games/ whose spec names the environment's store path."""
    attr = f"env-{platform}-{id.replace('.', '_')}"
    env = tmp_path / "store" / f"aaaa-{attr}"
    (env / "share" / "gotg").mkdir(parents=True)
    (env / "share" / "gotg" / "native-port").touch()
    spec = tmp_path / "state" / "games" / f"{platform}.{id}" / "share" / "gotg"
    spec.mkdir(parents=True)
    (spec / "spec.json").write_text(json.dumps({"version": 1, "attr": attr, "env": str(env)}))
    monkeypatch.setenv("GOTG_STATE_DIR", str(tmp_path / "state"))
    monkeypatch.delenv("GOTG_ROOTS_DIR", raising=False)


def test_emulate_is_offered_from_a_game_built_by_a_library(env, tmp_path, monkeypatch):
    """No roots/ at all: the spec is where the environment is found."""
    ported_from_library(tmp_path, monkeypatch)
    (tmp_path / "n64.nix").write_text("{}")
    assert "emulate" in variants_for(game(), tmp_path)


def test_another_games_spec_does_not_lend_its_port(env, tmp_path, monkeypatch):
    ported_from_library(tmp_path, monkeypatch, id="usa.mario")
    (tmp_path / "n64.nix").write_text("{}")
    assert "emulate" not in variants_for(game(), tmp_path)


def test_emulate_is_offered_for_a_game_that_replaces_the_emulator(env, tmp_path, monkeypatch):
    """A native port is the launch, and this is the way back to the emulator."""
    ported(tmp_path, monkeypatch)
    (tmp_path / "n64.nix").write_text("{}")
    assert "emulate" in variants_for(game(), tmp_path)


def test_emulate_is_not_offered_for_a_composite(env, tmp_path, monkeypatch):
    """A composite has no file of its own for the emulator to run."""
    ported(tmp_path, monkeypatch)
    (tmp_path / "n64.nix").write_text("{}")
    party = Game(id="usa.zelda", platform="n64", title="A Party", handler="composite")
    assert "emulate" not in variants_for(party, tmp_path)


def test_emulate_is_not_offered_for_a_game_with_only_its_own_settings(env, tmp_path, monkeypatch):
    """The common kind of per-game environment: the same emulator with settings
    added. Swapping it for the bare platform would only drop them."""
    monkeypatch.setenv("GOTG_ROOTS_DIR", str(tmp_path / "roots"))
    (env / "usa.zelda.nix").write_text("{}")
    (tmp_path / "n64.nix").write_text("{}")
    assert "emulate" not in variants_for(game(), tmp_path)


def test_emulate_needs_a_platform_emulator_to_fall_back_to(env, tmp_path, monkeypatch):
    ported(tmp_path, monkeypatch)
    assert "emulate" not in variants_for(game(), tmp_path)


def test_emulate_sits_beside_the_mods(env, tmp_path, monkeypatch):
    ported(tmp_path, monkeypatch)
    (env / "usa.zelda.60fps.nix").write_text("{}")
    (tmp_path / "n64.nix").write_text("{}")
    assert variants_for(game(), tmp_path) == ("60fps", "emulate")


def test_a_game_with_no_json_runs_plain_and_starts_on_it(env):
    assert plain_and_default(game(), ("hd", "rando")) == (True, None)


def test_a_game_whose_plain_build_does_not_run_starts_on_its_default(env):
    (env / "usa.zelda.json").write_text(json.dumps({"plain_runs": False, "default_variant": "rando"}))
    assert plain_and_default(game(), ("hd", "rando")) == (False, "rando")


def test_without_a_usable_default_it_starts_on_the_first_mod(env):
    (env / "usa.zelda.json").write_text(json.dumps({"plain_runs": False, "default_variant": "gone"}))
    assert plain_and_default(game(), ("hd", "rando")) == (False, "hd")


def test_a_declared_default_is_chosen_even_where_plain_runs(env):
    (env / "usa.zelda.json").write_text(json.dumps({"default_variant": "rando"}))
    assert plain_and_default(game(), ("hd", "rando")) == (True, "rando")


def test_with_no_mod_left_plain_is_all_there_is(env):
    (env / "usa.zelda.json").write_text(json.dumps({"plain_runs": False}))
    assert plain_and_default(game(), ()) == (True, None)


def test_the_real_gta_vi_starts_on_pengvin_on_amd_and_darner_elsewhere(monkeypatch):
    from pathlib import Path

    monkeypatch.setenv("GOTG_UI_ENV", str(Path(__file__).resolve().parents[2] / "src" / "client" / "env"))
    gta = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="GTA VI", handler="directory")
    builds = listed(gta, card="amd")[0]
    assert builds == ("darner", "pengvin", "vodka-continued", "vodka-continued-series-s"), "larp is kept for its saves"
    assert plain_and_default(gta, builds, card="amd") == (False, "pengvin")
    for card in ("nvidia", "intel", "unknown"):
        # PengVIn is offered on AMD cards only: it crashed NVIDIA's driver.
        assert listed(gta, card=card)[0] == ("darner", "vodka-continued", "vodka-continued-series-s")
        assert plain_and_default(gta, listed(gta, card=card)[0], card=card) == (False, "darner")


def test_the_cards_default_comes_before_the_declared_one(env):
    said = {"plain_runs": False, "default_variant": "rando", "default_variant_by_gpu": {"amd": "hd"}}
    (env / "usa.zelda.json").write_text(json.dumps(said))
    assert plain_and_default(game(), ("hd", "rando"), card="amd") == (False, "hd")
    assert plain_and_default(game(), ("hd", "rando"), card="nvidia") == (False, "rando")
    # A card default that is not a build here, or a game whose plain build runs: the declared one.
    assert plain_and_default(game(), ("rando",), card="amd") == (False, "rando")
    (env / "usa.zelda.json").write_text(json.dumps({**said, "plain_runs": True}))
    assert plain_and_default(game(), ("hd", "rando"), card="amd") == (True, "rando")


def test_the_card_is_read_as_the_client_reads_it(env, tmp_path, monkeypatch):
    (env / "usa.zelda.json").write_text(
        json.dumps({"plain_runs": False, "default_variant": "rando", "default_variant_by_gpu": {"amd": "hd"}})
    )
    drm = tmp_path / "drm"
    (drm / "card0" / "device").mkdir(parents=True)
    (drm / "card0" / "device" / "vendor").write_text("0x1002\n")
    monkeypatch.delenv("GOTG_GPU_VENDOR", raising=False)
    monkeypatch.setenv("GOTG_DRM_DIR", str(drm))
    assert plain_and_default(game(), ("hd", "rando")) == (False, "hd")
    monkeypatch.setenv("GOTG_GPU_VENDOR", "nvidia")
    assert plain_and_default(game(), ("hd", "rando")) == (False, "rando")


def test_listing_reads_the_files_and_never_asks(env, tmp_path, monkeypatch):
    # The menu opens on this, so the client's answer must not be waited for here.
    for name in ("usa.zelda.rando.nix", "usa.zelda.hd.nix"):
        (env / name).touch()
    log = client_saying(tmp_path, monkeypatch, "rando")
    assert listed(game()) == (("hd", "rando"), True)
    assert not log.exists()


def test_listing_a_game_with_no_variant_files_needs_no_check(env):
    assert listed(game()) == ((), False)


REAL = __import__("pathlib").Path(__file__).resolve().parents[2] / "src" / "client" / "env"


@pytest.mark.parametrize(
    ("platform", "id", "names", "said"),
    [
        # A decomp is native wherever it sits; the emulator is emulate, never vanilla.
        (
            "n64",
            "usa.super_mario_64",
            ("pc", "pc-2p"),
            {None: "emulate", "pc": "native", "pc-2p": "native splitscreen · 2 screens"},
        ),
        ("gamecube", "usa.mario_party_4_rev1", ("dx", "pc"), {None: "emulate", "dx": "dx", "pc": "native"}),
        ("n64", "usa.paper_mario", ("paperboat",), {None: "emulate", "paperboat": "native"}),
        # The port is the plain game: emulate is the way back, and one native is enough.
        (
            "gamecube",
            "usa.animal_crossing",
            ("emulate", "mp", "mp-2p", "mp-host"),
            {
                None: "native",
                "emulate": "emulate",
                "mp": "online · join a town",
                "mp-2p": "online splitscreen · 2 screens",
                "mp-host": "online · host your town",
            },
        ),
        (
            "n64",
            "usa.legend_of_zelda_ocarina_of_time_rev2",
            ("2p", "rando"),
            {None: "native", "2p": "splitscreen · 2 screens", "rando": "rando"},
        ),
        (
            "gamecube",
            "usa.legend_of_zelda_four_swords_adventures",
            ("2p",),
            {None: "emulate", "2p": "splitscreen · 2 screens"},
        ),
        (
            "n64",
            "usa.mario_party_3",
            ("combo", "combo-mp2"),
            {None: "emulate", "combo": "combo · MP3 + MP2 + MP1", "combo-mp2": "combo · MP3 + MP2"},
        ),
        (
            "switch",
            "world.legend_of_zelda_breath_of_the_wild",
            ("120fps", "60fps"),
            {None: "emulate", "120fps": "120 fps", "60fps": "60 fps"},
        ),
        # PengVIn is a native runtime, but GTA's builds are told apart by name.
        (
            "xboxseries",
            "world.grand_theft_auto_vi",
            ("darner", "pengvin"),
            {None: "emulate", "darner": "darner", "pengvin": "pengvin"},
        ),
    ],
)
def test_labels_for_the_real_environments(platform, id, names, said):
    from gotg_ui.variants import labels_for

    assert labels_for(Game(id=id, platform=platform, title="", handler="single_file"), names, REAL) == said


def test_a_native_build_keeps_the_name_its_json_gives_it():
    from gotg_ui.variants import arrange

    shown = arrange(("darner", "pengvin"), {"names": {"pengvin": "pengvin"}}, False, frozenset({"pengvin"}))
    assert shown["pengvin"].label == "pengvin"


def test_a_native_build_with_no_name_of_its_own_is_still_native():
    from gotg_ui.variants import arrange

    assert arrange(("paperboat",), {}, False, frozenset({"paperboat"}))["paperboat"].label == "native"


def test_the_website_labels_every_build_as_the_picker_does():
    from gotg.ports import available
    from gotg_ui.variants import describe

    for directory in sorted((REAL / "games").iterdir()):
        for entry in sorted({".".join(p.name.split(".")[:2]) for p in directory.glob("*.nix")}):
            website = {
                b["variant"] or None: (b["label"], b.get("group"), b.get("member"))
                for b in available(REAL / "games", directory.name, entry)
            }
            names = tuple(v for v in website if v)
            game = Game(id=entry, platform=directory.name, title="", handler="single_file")
            picker = {k: (v.label, v.group, v.member) for k, v in describe(game, names, REAL).items()}
            if None not in website:  # no file of its own: the page falls back to the same "emulate"
                picker.pop(None)
            assert website == picker, entry


def test_gta_vis_vodka_continued_is_one_drop_down_of_series_x_and_s_and_no_default():
    from gotg_ui.variants import describe

    gta = Game(id="world.grand_theft_auto_vi", platform="xboxseries", title="GTA VI", handler="directory")
    builds = listed(gta, REAL)[0]
    shown = describe(gta, builds, REAL)
    assert shown["vodka-continued"].label == "Vodka Continued · Series X"
    assert shown["vodka-continued-series-s"].label == "Vodka Continued · Series S"
    assert shown["vodka-continued-series-s"].group == "Vodka Continued"
    for card in ("nvidia", "amd", "intel", "unknown"):
        assert plain_and_default(gta, builds, REAL, card=card)[1] != "vodka-continued"
