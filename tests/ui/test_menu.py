"""The action menu a pick opens: three verbs beside the tile.

No pygame here — the cases worth holding are which side the panel lands on,
what confirming means, and that the cursor arithmetic never names a verb that
is not there.
"""

from __future__ import annotations

import pytest

from gotg_ui.catalog import Game
from gotg_ui.menu import ACTIONS, MODS, PLAIN, Menu


def game(id="usa.zelda", platform="n64"):
    return Game(id=id, platform=platform, title="A Game", handler="single_file")


def test_the_verbs_in_order():
    assert [label for label, _ in ACTIONS] == ["Play Game", "Configure", "Storage", "Add to Steam"]


def test_opening_holds_the_game_and_starts_on_play():
    m = Menu(game(), tile_index=0)
    assert m.game.id == "usa.zelda"
    assert m.selected == 0
    assert m.action == "play"


def test_moving_walks_and_clamps():
    m = Menu(game(), tile_index=0)
    m.move(1)
    assert m.action == "install"  # not here yet, so Install sits under Play
    m.move(1)
    assert m.action == "configure"
    m.move(1)
    assert m.action == "storage"
    m.move(1)
    assert m.action == "steam-add"
    m.move(1)
    assert m.action == "steam-add", "clamped at the ends, not wrapped"
    m.move(-5)
    assert m.action == "play"


@pytest.mark.parametrize(
    ("tile_index", "side"),
    [
        (0, "right"),
        (1, "right"),
        (2, "right"),
        (3, "left"),
        (4, "left"),
        (5, "right"),
        (7, "right"),
        (8, "left"),
        (9, "left"),
    ],
)
def test_the_panel_lands_on_the_open_side_of_the_tile(tile_index, side):
    # A tile in the right columns would push its panel off screen; the panel
    # goes where the room is, decided by column alone so both rows agree.
    assert Menu(game(), tile_index=tile_index).side == side


def test_selecting_an_item_by_index_is_refused_off_the_list():
    m = Menu(game(), tile_index=0)
    assert m.select(4) is True
    assert m.action == "steam-add"
    assert m.select(5) is False
    assert m.action == "steam-add", "a refused select leaves the cursor"
    assert m.select(-1) is False


# --- uninstall, only for a game that is here ------------------------------------


def test_a_game_that_is_here_gets_uninstall_last():
    m = Menu(game(), tile_index=0, installed=True)
    assert [label for label, _ in m.actions] == [
        "Play Game",
        "Configure",
        "Storage",
        "Add to Steam",
        "Uninstall",
    ]
    m.move(10)
    assert m.action == "uninstall"


def test_a_game_that_is_not_here_has_no_uninstall_to_press():
    m = Menu(game(), tile_index=0, installed=False)
    assert len(m.actions) == 5  # Play, Install, Configure, Storage, Add to Steam
    m.move(10)
    assert m.action == "steam-add"
    assert m.select(5) is False


# --- mods, as a menu you walk into ------------------------------------------


def with_mods(installed=False):
    return Menu(game(), tile_index=0, installed=installed, variants=("dx", "rando", "remix"))


def test_a_game_with_no_variants_is_the_menu_it_always_was():
    # Plus the one row its presence decides: Install while it is not here,
    # Uninstall once it is.
    labels = [label for label, _ in ACTIONS]
    assert [label for label, _ in Menu(game(), 0, installed=True).actions] == [*labels, "Uninstall"]
    assert [label for label, _ in Menu(game(), 0).actions] == ["Play Game", "Install", *labels[1:]]


def test_the_mods_row_comes_first_and_names_what_is_chosen():
    # First, because it decides what every row under it means.
    m = with_mods()
    label, verb = m.actions[0]
    assert verb == MODS and label == f"Mods: {PLAIN}"
    assert [v for _, v in m.actions[1:]] == ["play", "install", "configure", "storage", "steam-add"]


def test_opening_the_row_replaces_the_verbs_with_the_variants():
    m = with_mods()
    assert m.confirm() is None, "opening the list does nothing to the game"
    assert [label for label, _ in m.actions] == ["Back", PLAIN, "dx", "rando", "remix"]


def test_choosing_a_variant_comes_back_to_the_verbs():
    m = with_mods()
    m.confirm()
    m.select(3)  # rando: Back, the plain game, dx, rando...
    assert m.confirm() is None, "choosing a mod is not doing anything to it yet"
    assert m.variant == "rando"
    assert m.actions[0][0] == "Mods: rando"
    assert m.selected == 0, "back at the top, on a verb"


def test_the_plain_game_can_be_chosen_back():
    m = with_mods()
    m.confirm()
    m.select(2)
    m.confirm()
    assert m.variant == "dx"
    m.confirm()  # the mods row again
    m.select(1)  # the plain game
    m.confirm()
    assert m.variant is None


def test_a_second_visit_starts_on_the_current_variant():
    m = with_mods()
    m.confirm()
    m.select(4)
    m.confirm()
    assert m.variant == "remix"
    m.confirm()
    assert m.action == "variant:remix", "the list opens where it was left"


def test_backing_out_of_the_list_keeps_the_variant():
    m = with_mods()
    m.confirm()
    m.select(2)
    m.confirm()
    m.confirm()  # open it again
    m.select(0)  # Back
    assert m.confirm() is None
    assert m.variant == "dx" and not m.expanded


def test_a_verb_is_what_leaves_the_menu():
    m = with_mods()
    m.confirm()
    m.select(2)
    m.confirm()
    m.select(1)  # Play Game, under the mods row
    assert m.confirm() == "play"
    assert m.variant == "dx", "and it carries the mod with it"


def test_every_verb_still_reachable_with_a_mod_chosen():
    m = with_mods(installed=True)
    verbs = [verb for _, verb in m.actions]
    assert verbs == [MODS, "play", "configure", "storage", "steam-add", "uninstall"]


def test_the_cursor_never_names_a_row_that_is_not_there():
    m = with_mods()
    for _ in range(20):
        m.move(1)
    assert m.action == m.actions[-1][1]
    for _ in range(20):
        m.move(-1)
    m.confirm()  # into the list, from the mods row at the top
    for _ in range(20):
        m.move(1)
    assert m.action == "variant:remix", "the last variant, not past it"


def test_uninstall_is_about_the_game_rather_than_a_mod():
    # `gotg uninstall` takes the game's bytes and every launcher with them, so
    # the row means the same thing whichever mod is chosen — the app does not
    # hand it one.
    m = with_mods(installed=True)
    m.confirm()
    m.select(2)
    m.confirm()
    assert m.variant == "dx"
    m.selected = len(m.actions) - 1
    assert m.confirm() == "uninstall"


# --- where the panel goes --------------------------------------------------


def _game():
    from gotg_ui.catalog import Game

    return Game(id="usa.a", platform="n64", title="A Game", handler="rom")


def test_a_menu_in_a_list_opens_towards_the_room():
    # The list is against the left edge and the art fills the right, so there
    # is only one side with anywhere to put a panel.
    from gotg_ui.menu import Menu

    assert Menu(_game(), 11, False, columns=1).side == "right"


def test_a_menu_in_a_grid_still_opens_away_from_the_edge():
    from gotg_ui.layout import COLUMNS
    from gotg_ui.menu import Menu

    assert Menu(_game(), 0, False).side == "right"
    assert Menu(_game(), COLUMNS - 1, False).side == "left"


def test_the_shape_defaults_to_the_grids():
    # Every caller that predates the second view keeps working unchanged.
    from gotg_ui.layout import COLUMNS
    from gotg_ui.menu import Menu

    assert Menu(_game(), 0, False).columns == COLUMNS


def test_a_game_that_is_not_here_can_be_installed_from_the_menu():
    # Play would install it too, and then run it; on a sofa that is the
    # wrong pair of things when what you want is the download to happen now
    # and the game later. Its own row, right under Play, only while the game
    # is not here.
    m = Menu(game(), 0, installed=False)
    verbs = [verb for _, verb in m.actions]
    assert verbs[:2] == ["play", "install"]
    assert "uninstall" not in verbs


def test_a_game_here_with_an_update_waiting_offers_update_under_play():
    m = Menu(game(), tile_index=0, installed=True, outdated=True)
    labels = [label for label, _ in m.actions]
    assert labels[:2] == ["Play Game", "Update"]
    assert ("Update", "update") in m.actions


def test_update_is_not_offered_while_installing_nor_without_an_update_nor_for_a_game_not_here():
    busy = Menu(game(), tile_index=0, installed=True, outdated=True, installing=True)
    assert ("Update", "update") not in busy.actions
    assert ("Update", "update") not in Menu(game(), tile_index=0, installed=True).actions
    assert ("Update", "update") not in Menu(game(), tile_index=0, installed=False, outdated=True).actions


def test_a_game_that_is_here_has_no_install_row():
    m = Menu(game(), 0, installed=True)
    verbs = [verb for _, verb in m.actions]
    assert "install" not in verbs
    assert verbs[-1] == "uninstall"


def test_install_is_still_there_with_a_mod_chosen():
    m = Menu(game(), 0, installed=False, variants=("60fps",))
    m.open_list(MODS)
    m.choose("variant:60fps")
    assert ("Install", "install") in m.actions


def test_a_game_on_its_way_offers_to_stop_rather_than_start_again():
    m = Menu(game(), 0, installed=False, installing=True)
    verbs = [verb for _, verb in m.actions]
    assert verbs[:2] == ["play", "cancel-install"]
    assert "install" not in verbs


# --- going back to a save ---------------------------------------------------


def test_a_game_with_its_own_saves_offers_them_under_play():
    m = Menu(game(), tile_index=0, installed=True, saves=frozenset({None}))
    assert [verb for _, verb in m.actions][:2] == ["play", "saves"]
    m.move(1)
    assert m.confirm() == "saves"


def test_no_saves_row_for_a_game_sharing_its_platforms_saves():
    m = Menu(game(), tile_index=0, installed=True)
    assert "saves" not in [verb for _, verb in m.actions]


def test_no_saves_row_for_a_game_that_is_not_here():
    m = Menu(game(), tile_index=0, saves=frozenset({None}))
    assert "saves" not in [verb for _, verb in m.actions]


def test_the_saves_row_follows_the_chosen_mod():
    # Each mod is its own environment: the row is there for the ones that
    # keep their saves to themselves, whatever the plain game does.
    m = Menu(game(), tile_index=0, installed=True, variants=("rando", "coop"), saves=frozenset({"rando"}))
    assert "saves" not in [verb for _, verb in m.actions]
    m.choose("variant:rando")
    assert "saves" in [verb for _, verb in m.actions]


def test_a_game_whose_plain_build_does_not_run_starts_on_its_default_and_offers_no_plain_game():
    m = Menu(game(), 0, installed=True, variants=("larp", "vodka"), plain_runs=False, default_variant="vodka")
    assert m.variant == "vodka"
    assert m.actions[0] == ("Mods: vodka", MODS)
    m.open_list(MODS)
    assert m.actions == [("Back", "back"), ("larp", "variant:larp"), ("vodka", "variant:vodka")]
    assert m.selected == 2


def test_without_a_default_it_starts_on_the_first_mod():
    m = Menu(game(), 0, variants=("larp", "vodka"), plain_runs=False)
    assert m.variant == "larp"


def test_a_game_whose_plain_build_runs_still_starts_on_the_plain_game():
    m = Menu(game(), 0, variants=("hd", "rando"))
    assert (m.variant, m.actions[0]) == (None, (f"Mods: {PLAIN}", MODS))
    m.open_list(MODS)
    assert (PLAIN, "variant:") in m.actions


# A menu opens before the client has said which mods cannot run here or which
# versions are installed; those rows fill in when the answers land.


def test_a_menu_checking_its_mods_spins_on_the_mods_row():
    m = Menu(game(), tile_index=0, variants=("hd", "rando"), checking_mods=True)
    assert m.actions[0] == (f"Mods: {PLAIN}", MODS)
    assert m.waiting(0)
    assert not m.waiting(1)
    assert m.spinning


def test_mods_the_client_rules_out_leave_and_the_spinner_stops():
    m = Menu(game(), tile_index=0, variants=("hd", "rando"), checking_mods=True)
    m.variants_heard(game().key, frozenset({"hd"}))
    assert m.variants == ("rando",)
    assert not m.spinning


def test_the_cursor_stays_on_its_verb_when_the_mods_row_goes():
    m = Menu(game(), tile_index=0, variants=("hd",), checking_mods=True)
    m.select(2)
    assert m.action == "install"
    m.variants_heard(game().key, frozenset({"hd"}))
    assert all(verb != MODS for _, verb in m.actions)
    assert m.action == "install"


def test_a_chosen_mod_that_cannot_run_falls_back_to_where_the_menu_starts():
    m = Menu(game(), tile_index=0, variants=("hd", "rando"), checking_mods=True, default_variant="rando")
    assert m.variant == "rando"
    m.variants_heard(game().key, frozenset({"rando"}))
    assert m.variant is None


def test_a_mod_only_game_moves_to_a_mod_that_can_run():
    m = Menu(game(), tile_index=0, variants=("hd", "rando"), checking_mods=True, plain_runs=False)
    assert m.variant == "hd"
    m.variants_heard(game().key, frozenset({"hd"}))
    assert m.variant == "rando"
    assert not m.plain_runs


def test_every_mod_ruled_out_brings_the_plain_game_back_and_closes_the_list():
    m = Menu(game(), tile_index=0, variants=("hd",), checking_mods=True, plain_runs=False)
    m.open_list(MODS)
    m.variants_heard(game().key, frozenset({"hd"}))
    assert m.expanded is None
    assert m.variant is None
    assert m.plain_runs
    assert m.action == "play"


def test_an_open_mods_list_keeps_its_cursor_when_a_row_leaves():
    m = Menu(game(), tile_index=0, variants=("a", "b", "c"), checking_mods=True)
    m.open_list(MODS)
    m.select(4)
    assert m.action == "variant:c"
    m.variants_heard(game().key, frozenset({"a"}))
    assert m.action == "variant:c"


def test_an_answer_about_another_game_is_ignored():
    m = Menu(game(), tile_index=0, variants=("hd",), checking_mods=True)
    m.variants_heard(game(id="usa.other").key, frozenset({"hd"}))
    m.versions_heard(game(id="usa.other").key, ("1.1", "1.0"))
    assert m.variants == ("hd",)
    assert m.spinning
    assert m.versions == ()


def test_a_menu_not_checking_ignores_a_late_answer():
    m = Menu(game(), tile_index=0, variants=("hd",))
    m.variants_heard(game().key, frozenset({"hd"}))
    assert m.variants == ("hd",)


def test_versions_landing_add_the_row_under_the_cursor_without_moving_it():
    m = Menu(game(), tile_index=0)
    m.select(1)
    assert m.action == "install"
    m.versions_heard(game().key, ("1.1", "1.0"))
    assert m.actions[0][1] == "versions"
    assert m.action == "install"


def test_the_stream_chooser_spins_while_it_asks_and_stops_when_heard():
    from gotg_ui.streaming import Chooser

    m = Menu(game(), tile_index=0, streamable=True)
    m.select(1)
    m.confirm()
    assert m.actions[1] == ("Asking…", "asking")
    assert m.waiting(1)
    m.heard(Chooser(f"{game().platform}/{game().id}", "").heard(()))
    assert m.actions[1] == ("No machine can stream this", "asking")
    assert not m.spinning


def split_game(variants=("pc", "pc-2p", "pc-3p", "pc-4p")):
    from gotg_ui.variants import arrange

    return Menu(game(), tile_index=0, variants=variants, shown=arrange(variants, {"names": {"pc": "native"}}))


def test_split_screens_are_one_row_in_mods_and_the_plain_game_is_emulate():
    m = split_game()
    assert m.actions[0][0] == "Mods: emulate"
    m.confirm()
    assert m.actions == [
        ("Back", "back"),
        ("emulate", "variant:"),
        ("native", "variant:pc"),
        ("native splitscreen …", "group:native splitscreen"),
    ]


def test_the_splitscreen_row_opens_the_number_of_screens_and_choosing_one_names_it():
    m = split_game()
    m.confirm()
    m.select(3)
    assert m.confirm() is None
    assert [label for label, _ in m.actions] == ["Back", "2 screens", "3 screens", "4 screens"]
    m.select(2)
    m.confirm()
    assert m.variant == "pc-3p" and m.expanded is None
    assert m.actions[0][0] == "Mods: native splitscreen · 3 screens"
    m.confirm()
    assert m.action == "group:native splitscreen", "Mods opens on the splitscreen row it was left on"
    m.confirm()
    assert m.action == "variant:pc-3p"


def test_back_from_the_screens_goes_to_mods_not_out_of_the_menu():
    m = split_game()
    m.confirm()
    m.select(3)
    m.confirm()
    m.close_list()
    assert m.expanded == MODS and m.action == "group:native splitscreen"
    m.close_list()
    assert m.expanded is None


def test_a_plain_game_split_is_just_splitscreen_and_sits_beside_other_mods():
    m = Menu(game(), 0, variants=("2p", "3p", "4p", "rando"), labels={None: "native"})
    m.confirm()
    assert [label for label, _ in m.actions] == ["Back", "native", "splitscreen …", "rando"]


def test_one_split_alone_is_a_row_of_its_own():
    m = Menu(game(), 0, variants=("2p", "rando"))
    m.confirm()
    assert [label for label, _ in m.actions] == ["Back", PLAIN, "splitscreen · 2 screens", "rando"]


def test_screens_ruled_out_below_two_close_the_screens_list():
    m = Menu(game(), 0, variants=("2p", "3p", "rando"), checking_mods=True)
    m.confirm()
    m.select(2)
    m.confirm()
    m.variants_heard(m.game.key, frozenset({"3p"}))
    assert m.expanded == MODS
    assert [label for label, _ in m.actions] == ["Back", PLAIN, "splitscreen · 2 screens", "rando"]


def test_frame_rates_are_one_row_and_one_alone_says_its_rate():
    m = Menu(game(), 0, variants=("120fps", "60fps", "enhanced"))
    m.confirm()
    assert [label for label, _ in m.actions] == ["Back", PLAIN, "frame rate …", "enhanced"]
    m.select(2)
    m.confirm()
    assert [label for label, _ in m.actions] == ["Back", "60 fps", "120 fps"]
    m.select(2)
    m.confirm()
    assert m.variant == "120fps" and m.actions[0][0] == "Mods: frame rate · 120 fps"
    lone = Menu(game(), 0, variants=("60fps",))
    lone.confirm()
    assert [label for label, _ in lone.actions] == ["Back", PLAIN, "60 fps"]


def test_a_group_the_game_declares_is_one_row_of_its_named_builds():
    from gotg_ui.variants import arrange

    variants = ("mp", "mp-2p", "mp-3p", "mp-host")
    said = {"names": {"mp": "online"}, "groups": {"online": {"mp": "join a town", "mp-host": "host your town"}}}
    m = Menu(game(), 0, variants=variants, shown=arrange(variants, said, plain_native=True))
    m.confirm()
    assert m.actions == [
        ("Back", "back"),
        ("native", "variant:"),
        ("online …", "group:online"),
        ("online splitscreen …", "group:online splitscreen"),
    ]
    m.select(2)
    m.confirm()
    assert [label for label, _ in m.actions] == ["Back", "join a town", "host your town"]
    m.select(2)
    m.confirm()
    assert m.variant == "mp-host" and m.actions[0][0] == "Mods: online · host your town"


# --- the star: the build a launch naming none runs, without asking ----------


def test_the_star_marks_its_build_in_mods_and_on_the_row():
    m = Menu(game(), 0, variants=("dx", "rando"), star="rando")
    assert m.variant == "rando", "a game with no last choice opens on its star"
    assert m.actions[0][0] == "Mods: rando ★"
    m.confirm()
    assert [label for label, _ in m.actions] == ["Back", PLAIN, "dx", "rando ★"]


def test_the_last_choice_still_comes_before_the_star():
    m = Menu(game(), 0, variants=("dx", "rando"), star="rando", last_variant="dx")
    assert m.variant == "dx"
    assert m.actions[0][0] == "Mods: dx"


def test_y_stars_the_row_under_the_cursor_and_again_takes_it_off():
    m = Menu(game(), 0, variants=("dx", "rando"))
    m.confirm()
    m.move(1)
    assert m.toggle_star() and m.star == "dx"
    assert "dx ★" in [label for label, _ in m.actions]
    assert m.toggle_star() and m.star is None


def test_the_plain_game_is_starred_as_the_empty_name():
    m = Menu(game(), 0, variants=("dx",))
    assert m.toggle_star() and m.star == ""
    assert m.actions[0][0] == f"Mods: {PLAIN} ★"


def test_a_plain_game_that_does_not_run_cannot_be_starred():
    m = Menu(game(), 0, variants=("vodka",), plain_runs=False)
    m.variant = None
    assert not m.toggle_star() and m.star is None


def test_back_and_a_game_without_mods_have_nothing_to_star():
    m = Menu(game(), 0, variants=("dx",))
    m.confirm()
    m.selected = 0
    assert m.action == "back" and not m.toggle_star()
    assert not Menu(game(), 0).toggle_star()


def test_a_mod_built_here_can_be_uninstalled_alone():
    m = Menu(game(), 0, installed=True, variants=("dx",), rooted=frozenset({None, "dx"}), last_variant="dx")
    assert ("Uninstall dx only", "uninstall-build") in m.actions
    assert m.actions[-1] == ("Uninstall", "uninstall"), "the whole game is still last"
    m.variant = None
    assert ("Uninstall emulate only", "uninstall-build") in m.actions, "the plain build, beside mods"


def test_a_build_that_is_not_here_or_a_game_without_mods_has_no_build_uninstall():
    m = Menu(game(), 0, installed=True, variants=("dx",), rooted=frozenset({None}), last_variant="dx")
    assert "uninstall-build" not in [v for _, v in m.actions]
    alone = Menu(game(), 0, installed=True, rooted=frozenset({None}))
    assert "uninstall-build" not in [v for _, v in alone.actions]


# --- the chooser: a launch naming no build, for a game with two or more -----


def chooser(**kw):
    return Menu(game(), 0, variants=("larp", "vodka"), choosing=True, **kw)


def test_the_chooser_is_mods_dont_ask_play_and_cancel():
    m = chooser(default_variant="vodka")
    assert [v for _, v in m.actions] == [MODS, "dont-ask", "play", "cancel"]
    assert m.variant == "vodka", "it opens on the game's default"


def test_the_chooser_says_which_builds_are_here_and_what_the_rest_fetch():
    m = chooser(rooted=frozenset({"vodka"}), download_bytes=2_100_000_000)
    m.confirm()
    assert [label for label, _ in m.actions] == [
        "Back",
        f"{PLAIN} · builds first, 2.1 GB to fetch",
        "larp · builds first, 2.1 GB to fetch",
        "vodka · installed",
    ]
    assert "builds first" in chooser().listed("larp") and "fetch" not in chooser().listed("larp")


def test_dont_ask_is_a_toggle_that_plays_nothing():
    m = chooser()
    m.selected = 1
    assert m.confirm() is None and m.dont_ask
    assert m.actions[1][0] == "Don't ask again: on"
    assert m.toggle_star() is False and not m.dont_ask, "Y is the same switch here"
    m.selected = 2
    assert m.confirm() == "play"
    m.selected = 3
    assert m.confirm() == "cancel"
