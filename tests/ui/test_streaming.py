"""Property under test: the registry's answer, through `gotg stream hosts
--json`, becomes the hosts a game menu's Stream is offered for -- and every way
it can be missing is "no hosts", never a crash or a host invented from half an
entry."""

from __future__ import annotations

import json
from pathlib import Path

import pytest

from gotg_ui.streaming import Host, ask, parse, who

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


@pytest.mark.parametrize("text", [None, "", "not json", "[]", answer(version=2), answer(version="1"), answer(hosts={})])
def test_nothing_garbage_or_another_version_is_no_hosts(text):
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


def test_ask_runs_stream_hosts_json(fake_client):
    fake_client.answer("stream", "hosts", "--json", stdout=FIXTURE)
    assert len(ask()) == 3
    assert fake_client.calls == [["stream", "hosts", "--json"]]


def test_an_older_client_no_service_and_no_client_are_all_no_hosts(fake_client, tmp_path, monkeypatch):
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
