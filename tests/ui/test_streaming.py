"""Property under test: the registry's answer, through `gotg stream hosts
--json`, becomes the "Stream to..." row -- and every way it can be missing is
"no row", never a crash or a host invented from half an entry."""

from __future__ import annotations

import json
from dataclasses import replace
from pathlib import Path

import pytest

from gotg_ui.streaming import Host, StreamRow, ask, label, parse, who

# Recorded from the registry's own service (feat/stream-registry): alice's
# token, two hosts of hers and one cluster host.
FIXTURE = (Path(__file__).parent / "fixtures" / "stream-hosts.json").read_text()


def answer(**overrides) -> str:
    data = json.loads(FIXTURE)
    data.update(overrides)
    return json.dumps(data)


def test_the_recorded_answer_is_read_whole_and_in_the_registrys_order():
    hosts = parse(FIXTURE)
    assert [(h.name, h.owner, h.shared) for h in hosts] == [
        ("desk", "alice", False),
        ("living-room", "alice", False),
        ("node2-gpu", "stream", True),
    ]
    desk = hosts[0]
    assert desk == Host(
        name="desk",
        backend="sunshine",
        address="192.168.0.10",
        port=47989,
        gpu="NVIDIA GeForce RTX 4080",
        capacity=1,
        owner="alice",
        shared=False,
        expires_at=1765800180,
    )
    assert desk.target == "192.168.0.10:47989"


@pytest.mark.parametrize("text", [None, "", "not json", "[]", answer(version=2), answer(version="1"), answer(hosts={})])
def test_nothing_garbage_or_another_version_is_no_row(text):
    assert parse(text) is None


def test_an_empty_list_is_an_answer_with_no_hosts():
    assert parse(answer(hosts=[])) == ()


@pytest.mark.parametrize(
    "broken",
    [
        {"port": "47989"},
        {"port": True},
        {"capacity": None},
        {"backend": "parsec"},
        {"shared": 1},
        {"name": ""},
        {"address": 7},
        {"expires_at": 1.5},
    ],
)
def test_a_malformed_entry_is_dropped_alone(broken):
    data = json.loads(FIXTURE)
    data["hosts"][1].update(broken)
    assert [h.name for h in parse(json.dumps(data))] == ["desk", "node2-gpu"]


def test_a_missing_field_drops_the_entry():
    data = json.loads(FIXTURE)
    del data["hosts"][0]["gpu"]
    assert [h.name for h in parse(json.dumps(data))] == ["living-room", "node2-gpu"]


def test_the_label_says_whose_it_is_and_what_it_seats_without_the_gpu():
    desk, living_room, cluster = parse(FIXTURE)
    assert label(desk) == "desk · yours · sunshine · 1 session"
    assert label(living_room) == "living-room · yours · sunshine · 1 session"
    assert label(cluster) == "node2-gpu · shared · wolf · 4 sessions"


def test_the_cursor_moves_within_the_row_and_an_empty_row_is_hidden():
    assert not StreamRow().visible and StreamRow().selected is None
    assert StreamRow().move(1) == StreamRow()
    row = StreamRow().heard(parse(FIXTURE))
    assert row.visible and row.selected.name == "desk"
    assert row.move(-1).cursor == 0
    assert row.move(1).move(1).move(1).selected.name == "node2-gpu"


def test_a_new_answer_keeps_the_cursor_on_the_same_host():
    hosts = parse(FIXTURE)
    row = StreamRow().heard(hosts).move(2)
    assert row.heard(hosts[1:]).selected.name == "node2-gpu"
    # Same name, other owner: not the same machine.
    mine = replace(hosts[2], owner="alice", shared=False)
    assert row.heard((mine, hosts[0])).selected == hosts[0]


def test_a_host_that_left_puts_the_cursor_on_the_nearest_one():
    hosts = parse(FIXTURE)
    row = StreamRow().heard(hosts).move(2)
    assert row.heard(hosts[:1]).selected.name == "desk"
    assert row.heard(()).selected is None


def test_no_answer_keeps_what_was_heard():
    row = StreamRow().heard(parse(FIXTURE)).move(1)
    assert row.heard(None) == row


def test_hosts_past_their_expiry_leave_between_asks():
    row = StreamRow().heard(parse(FIXTURE))
    assert [h.name for h in row.live(1765800190).hosts] == ["living-room", "node2-gpu"]
    assert not row.live(1765800200).visible


def test_ask_runs_stream_hosts_json(fake_client):
    fake_client.answer("stream", "hosts", "--json", stdout=FIXTURE)
    assert len(ask()) == 3
    assert fake_client.calls == [["stream", "hosts", "--json"]]


def test_an_older_client_no_service_and_no_client_are_all_no_row(fake_client, tmp_path, monkeypatch):
    assert ask() is None  # an older client: exit 0, nothing printed
    fake_client.answer("stream", "hosts", "--json", stderr="error: no GOTG service is configured", code=1)
    assert ask() is None
    monkeypatch.setenv("GOTG_BIN", str(tmp_path / "missing"))
    assert ask() is None


def test_who_is_connected_is_the_seats_in_player_order():
    players = [
        {"player": 1, "name": "Xbox 360 Controller", "node": "/dev/input/event20"},
        {"player": 2, "name": "", "node": "/dev/input/event21"},
        {"player": 3, "name": "Keyboard", "node": "keyboard"},
    ]
    assert who(players) == "P1 Xbox 360 Controller · P2 · P3 Keyboard"
    assert who([]) == ""
    assert who([{"player": "1", "name": "x"}, "junk"]) == ""
