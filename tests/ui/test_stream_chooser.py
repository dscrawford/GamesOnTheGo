"""Stream on a game: one row, then the machines that could run it, each with its state."""

from __future__ import annotations

import json
from dataclasses import replace
from pathlib import Path

import pytest

from gotg_ui import streaming
from gotg_ui.catalog import Game
from gotg_ui.menu import BACK, STREAM, Menu
from gotg_ui.streaming import Chooser, choice, parse_game

FIXTURE = Path(__file__).parent / "fixtures" / "stream-hosts-v2-game.json"
V1 = Path(__file__).parent / "fixtures" / "stream-hosts.json"
KEY = "n64/usa.zelda"


def machines():
    return parse_game(FIXTURE.read_text())


def game():
    return Game(id="usa.zelda", platform="n64", title="Zelda", handler="single_file")


def open_chooser(**kw):
    m = Menu(game(), tile_index=0, installed=True, streamable=True, **kw)
    m.selected = [v for _, v in m.actions].index(STREAM)
    assert m.confirm() is None
    return m


def test_the_v2_answer_is_read_without_this_machine():
    assert [m.name for m in machines()] == ["desktop", "study", "old-box", "attic", "gotg-cluster"]


@pytest.mark.parametrize("text", [None, "", "garbage", "[]", '{"version": 1, "hosts": []}', '{"version": 2}'])
def test_nothing_garbage_or_another_version_is_no_answer(text):
    assert parse_game(text) is None


def test_a_malformed_host_is_dropped_alone():
    data = json.loads(FIXTURE.read_text())
    del data["hosts"][1]["game"]
    assert [m.name for m in parse_game(json.dumps(data))] == ["study", "old-box", "attic", "gotg-cluster"]


def test_each_machine_says_its_state_and_greys_when_it_cannot():
    words = [(c.machine.name, c.state, c.able) for c in Chooser(KEY).heard(machines()).choices]
    assert words == [
        ("desktop", "ready", True),
        ("study", "locked", False),
        ("old-box", "older GOTG", False),
        ("attic", "installs first", True),
        ("gotg-cluster", "busy: streaming n64/usa.mario", False),
    ]


def test_a_host_behind_on_gotg_can_still_be_chosen():
    desktop = machines()[0]
    assert choice(desktop, "n64", frozenset({"desktop"})) == streaming.Choice(desktop, "older GOTG", True)


def test_a_platform_the_host_does_not_run_is_greyed():
    said = choice(replace(machines()[0], runnable=False), "ps2")
    assert (said.state, said.able) == ("does not run ps2", False)


def test_a_game_not_installed_installs_first_on_request_or_on_play():
    desktop = replace(machines()[0], installed=False)
    said = choice(desktop, "n64")
    assert (said.state, said.able, said.install) == ("installs first", True, True)
    said = choice(replace(desktop, builds_on_play=True), "n64")
    assert (said.state, said.able, said.install) == ("installs first", True, False)


def test_a_machine_installing_it_for_us_says_how_far_and_is_greyed():
    desktop = replace(machines()[0], installed=False)
    said = choice(desktop, "n64", installing={"desktop": "downloading 45%"})
    assert (said.state, said.able) == ("installing · downloading 45%", False)
    assert choice(desktop, "n64", installing={"desktop": ""}).state == "installing"
    # Installed by now: the registry's word wins.
    assert choice(machines()[0], "n64", installing={"desktop": ""}).state == "ready"


def test_installs_first_on_request_is_its_own_verb():
    desktop = replace(machines()[0], installed=False)
    m = open_chooser()
    m.heard(Chooser(KEY).heard((desktop,)))
    assert m.actions[m.selected] == ("desktop · installs first", "install-on:desktop")
    assert m.confirm() == "install-on:desktop"


def test_the_chooser_relabels_a_machine_as_its_install_goes():
    desktop = replace(machines()[0], installed=False)
    chooser = Chooser(KEY).heard((desktop,))
    assert chooser.installing({"desktop": "building the emulator · 3 of 12"}).choices[0].state == (
        "installing · building the emulator · 3 of 12"
    )
    assert chooser.installing({}).choices[0].state == "installs first"
    assert Chooser(KEY).installing({"desktop": ""}).asking


def test_a_host_on_a_newer_protocol_asks_for_an_update_here():
    said = choice(replace(machines()[0], protocol=streaming.PROTOCOL + 1), "n64")
    assert (said.state, said.able) == ("newer GOTG: update here", False)


def test_the_row_is_there_only_with_a_machine_besides_this_one():
    hosts = streaming.parse(V1.read_text())
    assert streaming.others(hosts)
    assert not streaming.others(tuple(replace(h, is_self=True) for h in hosts))
    assert not streaming.others(())


def test_one_stream_row_under_play_and_none_without_another_machine():
    assert [v for _, v in Menu(game(), 0, installed=True, streamable=True).actions][:2] == ["play", STREAM]
    assert STREAM not in [v for _, v in Menu(game(), 0, installed=True).actions]


def test_stream_opens_the_chooser_asking_then_the_cursor_on_the_first_ready():
    m = open_chooser()
    assert [label for label, _ in m.actions] == ["Back", "Asking…"]
    assert m.confirm() is None
    m.heard(Chooser(KEY).heard(machines()))
    assert m.actions[m.selected] == ("desktop · ready", "stream:desktop")
    assert m.confirm() == "stream:desktop"


def test_one_able_machine_still_shows_the_chooser():
    m = open_chooser()
    m.heard(Chooser(KEY).heard(machines()[:1]))
    assert m.expanded == STREAM
    assert [v for _, v in m.actions] == [BACK, "stream:desktop"]


def test_a_greyed_machine_is_not_chosen():
    m = open_chooser()
    m.heard(Chooser(KEY).heard(machines()))
    m.select(2)
    assert m.choice(2).state == "locked"
    assert m.confirm() is None
    assert m.expanded == STREAM


def test_back_leaves_the_chooser_and_an_answer_for_another_game_is_ignored():
    m = open_chooser()
    m.heard(Chooser("n64/usa.mario").heard(machines()))
    assert m.chooser.asking
    m.select(0)
    assert m.confirm() is None
    assert m.expanded is None


def test_no_answer_says_no_machine_rather_than_asking_forever():
    m = open_chooser()
    m.heard(Chooser(KEY).heard(None))
    assert [label for label, _ in m.actions] == ["Back", "No machine can stream this"]
    assert m.confirm() is None


def test_a_host_list_landing_while_the_menu_is_open_brings_the_stream_row_and_keeps_the_cursor():
    m = Menu(game(), 0, installed=True)
    m.select(len(m.actions) - 1)
    row = m.actions[m.selected]
    m.hosts_heard(True)
    assert STREAM in [v for _, v in m.actions]
    assert m.actions[m.selected] == row
    m.hosts_heard(False)
    assert STREAM not in [v for _, v in m.actions]
    assert m.actions[m.selected] == row


def test_the_chooser_asks_about_the_build_mods_names(fake_client):
    m = open_chooser(variants=("larp", "vodka"))
    assert m.chooser.variant == ""
    m.close_list()
    m.choose("variant:vodka")
    m.selected = [v for _, v in m.actions].index(STREAM)
    m.confirm()
    assert (m.chooser.game, m.chooser.variant) == (KEY, "vodka")
    streaming.ask_game(m.chooser.game, m.chooser.variant)
    streaming.ask_game(KEY)
    assert fake_client.calls == [
        ["stream", "hosts", "--game", KEY, "--variant", "vodka"],
        ["stream", "hosts", "--game", KEY],
    ]


def test_an_answer_for_another_build_of_the_game_is_ignored():
    m = open_chooser(variants=("vodka",))
    m.heard(Chooser(KEY, "vodka").heard(machines()))
    assert m.chooser.asking
    m.heard(Chooser(KEY).heard(machines()))
    assert not m.chooser.asking


def test_a_machine_with_only_the_mod_built_offers_the_plain_game_as_installs_first():
    # GTA VI on the desktop: larp and vodka built, the plain game not.
    data = json.loads(FIXTURE.read_text())
    data["hosts"][1]["game"].update(installed=False, variant="", installed_variants=["larp", "vodka"])
    m = open_chooser(variants=("larp", "vodka"))
    m.heard(Chooser(KEY).heard(parse_game(json.dumps(data))[:1]))
    assert m.actions[m.selected] == ("desktop · installs first", "install-on:desktop")
