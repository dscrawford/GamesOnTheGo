"""The streaming-host registry: heartbeats, expiry, and who sees whose machine."""

from __future__ import annotations

import json

import pytest
from harness import send, serve

from gotg.hosts import TTL, HostStore, parse_host
from gotg.service.app import Config
from gotg.tokens import RESERVED_NAMES, TokenStore

ADMIN = "admin-token"
STREAM = "stream-token"
DESK = {
    "name": "desk",
    "backend": "sunshine",
    "address": "192.168.0.10",
    "port": 47989,
    "gpu": "RTX 4080",
    "capacity": 1,
}


class Clock:
    def __init__(self, now: float = 1_000_000):
        self.now = now

    def __call__(self) -> float:
        return self.now


@pytest.fixture
def clock():
    return Clock()


@pytest.fixture
def hosts(tmp_path, clock):
    return HostStore(db=tmp_path / "hosts.db", clock=clock)


@pytest.fixture
def people(tmp_path):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    alice_deck = tokens.claim(tokens.mint_invite("alice-deck"))[1]
    alice_pc = tokens.claim(tokens.mint_invite("alice-pc"))[1]
    bob = tokens.claim(tokens.mint_invite("bob-pc"))[1]
    tokens.grant("alice", "stream")
    tokens.grant("bob", "stream")
    return tokens, {"alice-deck": alice_deck, "alice-pc": alice_pc, "bob": bob}


@pytest.fixture
def service(hosts, people):
    config = Config(token="client-token", admin_token=ADMIN, stream_token=STREAM)
    with serve(config, hosts=hosts, token_store=people[0]) as server:
        yield server.url


def post(url, host, token):
    return send(f"{url}/stream/hosts", method="POST", body=json.dumps(host).encode(), token=token)


def listing(url, token):
    status, _, body = send(f"{url}/stream/hosts", token=token)
    assert status == 200
    return json.loads(body)


def test_a_host_is_its_users_on_every_device_and_nobody_elses(service, people):
    tokens = people[1]
    status, _, body = post(service, DESK, tokens["alice-pc"])
    assert status == 200
    record = json.loads(body)
    assert record["owner"] == "alice" and record["shared"] is False
    assert record["expires_at"] == record["last_seen"] + TTL

    seen = listing(service, tokens["alice-deck"])
    assert seen["version"] == 1 and seen["heartbeat"] == 60
    assert [h["name"] for h in seen["hosts"]] == ["desk"]
    assert listing(service, tokens["bob"])["hosts"] == []


def test_the_wire_record_has_exactly_the_agreed_fields(service, people):
    post(service, DESK, people[1]["alice-pc"])
    (record,) = listing(service, people[1]["alice-pc"])["hosts"]
    assert set(record) == {
        "name", "backend", "address", "addresses", "port", "gpu", "capacity", "gate",
        "owner", "shared", "registered_at", "last_seen", "expires_at",
    }  # fmt: skip


def test_a_gate_is_optional_and_checked_like_a_port(service, people):
    token = people[1]["alice-pc"]
    assert post(service, {**DESK, "gate": 70000}, token)[0] == 400
    assert post(service, {**DESK, "gate": 48289}, token)[0] == 200
    assert [h["gate"] for h in listing(service, token)["hosts"]] == [48289]
    assert post(service, DESK, token)[0] == 200
    assert [h["gate"] for h in listing(service, token)["hosts"]] == [48100]


def test_a_registry_from_before_gates_gains_the_column(tmp_path):
    import sqlite3

    from gotg.hosts import HostStore

    db = tmp_path / "hosts.db"
    old = sqlite3.connect(db)
    old.execute(
        "CREATE TABLE hosts (owner TEXT NOT NULL, name TEXT NOT NULL, backend TEXT NOT NULL, address TEXT NOT NULL,"
        " port INTEGER NOT NULL, gpu TEXT NOT NULL, capacity INTEGER NOT NULL, registered_at INTEGER NOT NULL,"
        " last_seen INTEGER NOT NULL, PRIMARY KEY (owner, name))"
    )
    old.execute("INSERT INTO hosts VALUES ('alice', 'desk', 'sunshine', '10.0.0.2', 47989, '', 1, 0, 2000000000)")
    old.commit()
    old.close()
    assert [h["gate"] for h in HostStore(db=db).visible("alice")] == [48100]


def test_cluster_hosts_are_everybodys_and_come_after_your_own(service, people):
    wolf = {**DESK, "name": "gpu-node", "backend": "wolf", "address": "node3.cluster", "capacity": 4}
    assert post(service, wolf, STREAM)[0] == 200
    post(service, {**DESK, "name": "zz-desk"}, people[1]["bob"])
    hosts = listing(service, people[1]["bob"])["hosts"]
    assert [(h["name"], h["shared"]) for h in hosts] == [("zz-desk", False), ("gpu-node", True)]
    assert [h["name"] for h in listing(service, people[1]["alice-deck"])["hosts"]] == ["gpu-node"]


def test_a_heartbeat_keeps_it_and_three_missed_drop_it(service, people, clock):
    token = people[1]["alice-pc"]
    first = json.loads(post(service, DESK, token)[2])
    clock.now += 60
    again = json.loads(post(service, {**DESK, "capacity": 2}, token)[2])
    assert again["registered_at"] == first["registered_at"]
    assert again["last_seen"] == first["last_seen"] + 60 and again["capacity"] == 2
    clock.now += TTL
    assert len(listing(service, token)["hosts"]) == 1
    clock.now += 1
    assert listing(service, token)["hosts"] == []


def test_a_beat_after_expiry_is_a_new_registration(hosts, clock):
    first = hosts.beat("alice", parse_host(DESK))
    clock.now += TTL + 1
    second = hosts.beat("alice", parse_host(DESK))
    assert second["registered_at"] > first["registered_at"]


def test_delete_is_only_your_own(service, people):
    tokens = people[1]
    post(service, DESK, tokens["alice-pc"])
    assert send(f"{service}/stream/hosts/desk", method="DELETE", token=tokens["bob"])[0] == 404
    assert send(f"{service}/stream/hosts/desk", method="DELETE", token=tokens["alice-deck"])[0] == 200
    assert listing(service, tokens["alice-pc"])["hosts"] == []
    assert send(f"{service}/stream/hosts/desk", method="DELETE", token=tokens["alice-pc"])[0] == 404


def test_admin_lists_every_host(service, people):
    post(service, DESK, people[1]["alice-pc"])
    post(service, DESK, people[1]["bob"])
    post(service, {**DESK, "name": "gpu-node"}, STREAM)
    status, _, body = send(f"{service}/admin/hosts", token=ADMIN)
    assert status == 200
    assert [(h["owner"], h["name"]) for h in json.loads(body)["hosts"]] == [
        ("alice", "desk"),
        ("bob", "desk"),
        ("stream", "gpu-node"),
    ]
    assert send(f"{service}/admin/hosts", token=people[1]["bob"])[0] == 403


def test_the_stream_token_opens_stream_and_nothing_else(service):
    assert send(f"{service}/stream/hosts", token=STREAM)[0] == 200
    assert send(f"{service}/saves/x", token=STREAM)[0] == 401
    assert send(f"{service}/admin/hosts", token=STREAM)[0] == 401
    assert send(f"{service}/stream/hosts", token=ADMIN)[0] == 401
    assert send(f"{service}/stream/hosts", token=None)[0] == 401
    assert "stream" in RESERVED_NAMES


@pytest.mark.parametrize(
    ("change", "says"),
    [
        ({"name": "Desk"}, "name"),
        ({"name": "../x"}, "name"),
        ({"backend": "parsec"}, "backend"),
        ({"address": "http://desk"}, "address"),
        ({"address": "desk:47989"}, "address"),
        ({"port": 0}, "port"),
        ({"port": "47989"}, "port"),
        ({"port": True}, "port"),
        ({"capacity": 0}, "capacity"),
        ({"capacity": 65}, "capacity"),
        ({"gpu": "x" * 65}, "gpu"),
        ({"gpu": "a\nb"}, "gpu"),
        ({"addresses": "192.168.0.10,100.64.0.1"}, "addresses"),
        ({"addresses": ["100.64.0.1", "http://desk"]}, "address"),
        ({"addresses": [f"10.0.0.{i}" for i in range(8)]}, "addresses"),
    ],
)
def test_a_bad_field_is_a_400_naming_it(service, people, change, says):
    status, _, body = post(service, {**DESK, **change}, people[1]["bob"])
    assert status == 400
    assert says in json.loads(body)["error"]


def test_addresses_are_normalised():
    assert parse_host({**DESK, "address": "Desk.Lan"})["address"] == "desk.lan"
    assert parse_host({**DESK, "address": "fe80:0:0::1"})["address"] == "fe80::1"


def test_addresses_start_with_address_deduplicated_and_normalised():
    asked = {**DESK, "addresses": ["100.64.0.1", "192.168.0.10", "Desk.Lan", "100.64.0.1"]}
    assert parse_host(asked)["addresses"] == ["192.168.0.10", "100.64.0.1", "desk.lan"]
    assert parse_host(DESK)["addresses"] == ["192.168.0.10"]
    assert len(parse_host({**DESK, "addresses": [f"10.0.0.{i}" for i in range(7)]})["addresses"]) == 8


def test_every_address_is_listed_and_a_beat_without_them_keeps_only_address(service, people):
    token = people[1]["alice-pc"]
    assert post(service, {**DESK, "addresses": ["192.168.0.10", "100.64.0.1"]}, token)[0] == 200
    (record,) = listing(service, token)["hosts"]
    assert (record["address"], record["addresses"]) == ("192.168.0.10", ["192.168.0.10", "100.64.0.1"])
    assert post(service, DESK, token)[0] == 200
    assert [h["addresses"] for h in listing(service, token)["hosts"]] == [["192.168.0.10"]]


def test_a_registry_from_before_addresses_reads_each_host_at_its_address(tmp_path, clock):
    import sqlite3

    db = tmp_path / "hosts.db"
    old = sqlite3.connect(db)
    old.execute(
        "CREATE TABLE hosts (owner TEXT NOT NULL, name TEXT NOT NULL, backend TEXT NOT NULL, address TEXT NOT NULL,"
        " port INTEGER NOT NULL, gpu TEXT NOT NULL, capacity INTEGER NOT NULL, registered_at INTEGER NOT NULL,"
        " last_seen INTEGER NOT NULL, gate INTEGER NOT NULL DEFAULT 48100, PRIMARY KEY (owner, name))"
    )
    old.execute(
        "INSERT INTO hosts VALUES ('alice', 'desk', 'sunshine', '10.0.0.2', 47989, '', 1, 0, 2000000000, 48100)"
    )
    old.commit()
    old.close()
    store = HostStore(db=db, clock=clock)
    assert [h["addresses"] for h in store.visible("alice", v2=True)] == [["10.0.0.2"]]
    store.beat("alice", parse_host({**DESK, "address": "10.0.0.2", "addresses": ["100.64.0.2"]}))
    assert [h["addresses"] for h in store.visible("alice")] == [["10.0.0.2", "100.64.0.2"]]


def test_shapes_and_methods(service, people):
    bob = people[1]["bob"]
    assert send(f"{service}/stream/hosts", method="POST", body=b"{", token=bob)[0] == 400
    assert send(f"{service}/stream/hosts", method="POST", body=b"[]", token=bob)[0] == 400
    missing = {k: v for k, v in DESK.items() if k != "gpu"}
    assert b"gpu" in post(service, missing, bob)[2]
    assert send(f"{service}/stream/hosts", method="PUT", body=b"{}", token=bob)[0] == 405
    assert send(f"{service}/stream/hosts/desk", token=bob)[0] == 405
    assert send(f"{service}/stream/elsewhere", token=bob)[0] == 404
    assert send(f"{service}/stream/hosts/a/b", token=bob)[0] == 404


def test_the_service_tokens_do_not_stream(hosts):
    config = Config(token="client-token", index_token="index-token", library_token="lib-token")
    with serve(config, hosts=hosts) as server:
        assert send(f"{server.url}/stream/hosts", token="index-token")[0] == 403
        assert send(f"{server.url}/stream/hosts", token="lib-token")[0] == 403


def test_legacy_streams_as_the_legacy_user(hosts, tmp_path):
    tokens = TokenStore(db=tmp_path / "legacy.db")
    tokens.grant("daniel", "stream")
    with serve(Config(token="client-token", legacy_user="daniel"), hosts=hosts, token_store=tokens) as server:
        record = json.loads(post(server.url, DESK, "client-token")[2])
        assert record["owner"] == "daniel"


def test_no_store_is_a_503(people):
    with serve(Config(token="client-token"), token_store=people[0]) as server:
        assert send(f"{server.url}/stream/hosts", token=people[1]["bob"])[0] == 503


def test_the_stream_token_must_be_its_own(tmp_path):
    with pytest.raises(ValueError, match="stream token"):
        Config(token="same", stream_token="same").validate()


def test_a_pod_without_the_token_store_does_not_guess_whose_host(hosts, people):
    tokens, held = people
    with (
        serve(Config(token="api-token"), token_store=tokens) as api,
        serve(Config(token="library-token", auth_url=api.url), hosts=hosts) as library,
    ):
        assert send(f"{library.url}/stream/hosts", token=held["bob"])[0] == 503
