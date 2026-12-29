"""Property under test: a game's menu opens on the build last chosen for it,
so a mod installed behind the grid is the one its next Play runs."""

from __future__ import annotations

from types import SimpleNamespace

from gotg_ui.builds import PLAIN, Builds
from gotg_ui.catalog import Game
from gotg_ui.installs import Installs
from gotg_ui.menu import Menu
from gotg_ui.plans import keeps_build


def game(id="usa.paper_mario", platform="n64"):
    return Game(id=id, platform=platform, title="Paper Mario", handler="single_file")


def test_a_chosen_mod_is_kept_across_a_restart(tmp_path):
    Builds.open(tmp_path / "builds.json").keep(game(), "paperboat")
    assert Builds.open(tmp_path / "builds.json").last(game()) == "paperboat"


def test_the_plain_game_is_kept_as_plain(tmp_path):
    kept = Builds.open(tmp_path / "builds.json").keep(game(), None)
    assert kept.last(game()) == PLAIN
    assert kept.last(game("usa.zelda")) is None


def test_no_file_and_a_bad_file_remember_nothing(tmp_path):
    assert Builds.open(tmp_path / "none.json").last(game()) is None
    (tmp_path / "bad.json").write_text("[1, 2")
    assert Builds.open(tmp_path / "bad.json").last(game()) is None


def test_the_menu_reopens_on_the_installed_mod_not_the_default():
    m = Menu(game(), 0, installed=True, variants=("hd", "rando"), default_variant="hd", last_variant="rando")
    assert m.variant == "rando"
    assert m.action == "mods" and "rando" in m.actions[0][0]


def test_the_plain_game_chosen_beats_a_default_mod():
    m = Menu(game(), 0, variants=("hd", "rando"), default_variant="hd", last_variant=PLAIN)
    assert m.variant is None


def test_a_build_no_longer_offered_falls_back_to_the_default():
    assert Menu(game(), 0, variants=("hd",), default_variant="hd", last_variant="gone").variant == "hd"
    plain_only = Menu(
        game(), 0, variants=("hd", "rando"), plain_runs=False, default_variant="rando", last_variant=PLAIN
    )
    assert plain_only.variant == "rando"


def test_a_remembered_mod_the_client_disables_falls_back():
    m = Menu(game(), 0, variants=("hd", "rando"), checking_mods=True, default_variant="hd", last_variant="rando")
    m.variants_heard(game().key, frozenset({"rando"}))
    assert m.variant == "hd"


def test_the_verbs_that_keep_a_build():
    assert all(keeps_build(v) for v in ("play", "install", "steam-add", "stream:desk", "install-on:desk"))
    assert not any(keeps_build(v) for v in ("configure", "storage", "saves", "uninstall", "update", "cancel-install"))


def test_an_install_running_says_its_build():
    installs = Installs()
    assert installs.variant(game().key) is None
    installs._running[game().key] = SimpleNamespace(variant="rando")
    assert installs.variant(game().key) == "rando"


def test_a_remembered_drop_down_member_reopens_in_its_drop_down():
    from gotg_ui.variants import arrange

    variants = ("mp", "mp-2p", "mp-3p", "mp-host")
    said = {"names": {"mp": "online"}, "groups": {"online": {"mp": "join a town", "mp-host": "host your town"}}}
    m = Menu(
        game(),
        0,
        installed=True,
        variants=variants,
        shown=arrange(variants, said, plain_native=True),
        plain_runs=True,
        default_variant="mp",
        last_variant="mp-3p",
    )
    assert m.variant == "mp-3p" and m.actions[0][0] == "Mods: online splitscreen · 3 screens"
    m.confirm()
    assert m.actions[m.selected] == ("online splitscreen …", "group:online splitscreen")
    m.confirm()
    assert m.actions[m.selected] == ("3 screens", "variant:mp-3p")
