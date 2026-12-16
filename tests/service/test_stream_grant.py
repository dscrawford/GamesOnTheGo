"""The `stream` grant: off by default, per user, and checked on every /stream route that acts for one."""

from __future__ import annotations

import json

import pytest
from harness import send, serve

from gotg.hosts import HostStore
from gotg.service.app import Config
from gotg.tokens import TokenStore

ADMIN = "admin-token"
STREAM = "stream-token"
DESK = {"name": "desk", "backend": "wolf", "address": "192.168.0.6", "port": 47989, "gpu": "", "capacity": 1}


@pytest.fixture
def store(tmp_path):
    return TokenStore(db=tmp_path / "tokens.db")


@pytest.fixture
def held(store):
    """dscrawford holds the grant on both devices; alice has a token and nothing more."""
    store.grant("dscrawford", "stream")
    return {name: store.claim(store.mint_invite(name))[1] for name in ("dscrawford-wolf", "dscrawford-pc", "alice-pc")}


@pytest.fixture
def url(tmp_path, store, held):
    config = Config(token="client-token", admin_token=ADMIN, stream_token=STREAM)
    with serve(config, token_store=store, hosts=HostStore(db=tmp_path / "hosts.db")) as server:
        yield server.url


def call(url, path, token, method="GET", body=None):
    status, _, raw = send(f"{url}{path}", method=method, body=body, token=token)
    return status, json.loads(raw) if raw else None


# --- the store ---------------------------------------------------------------


def test_nobody_holds_it_until_granted(store):
    assert not store.has_grant("alice", "stream")
    assert store.grant("alice", "stream") is True
    assert store.has_grant("alice", "stream")
    assert store.grant("alice", "stream") is False
    assert [(g["user"], g["grant"]) for g in store.grants()] == [("alice", "stream")]


def test_a_revoke_holds_and_a_second_grant_is_a_new_row(store):
    store.grant("alice", "stream")
    assert store.revoke_grant("alice", "stream") is True
    assert store.revoke_grant("alice", "stream") is False
    assert not store.has_grant("alice", "stream") and store.grants() == []
    assert store.grant("alice", "stream") is True
    assert store.has_grant("alice", "stream")


def test_it_survives_a_reopen(tmp_path, store):
    store.grant("alice", "stream")
    assert TokenStore(db=tmp_path / "tokens.db").has_grant("alice", "stream")


@pytest.mark.parametrize(("user", "grant"), [("stream", "stream"), ("Alice", "stream"), ("alice", "admin")])
def test_only_a_known_grant_for_a_real_user(store, user, grant):
    with pytest.raises(ValueError, match="grant|user name"):
        store.grant(user, grant)


def test_revoking_it_ends_the_users_stream_sessions_and_nothing_else(store):
    store.grant("alice", "stream")
    store.grant("bob", "stream")
    device = store.claim(store.mint_invite("alice-pc"))[1]
    store.issue_stream_session("alice")
    (bobs,) = [store.issue_stream_session("bob")[0]]
    store.revoke_grant("alice", "stream")
    assert store.stream_sessions("alice") == []
    assert store.stream_sessions("bob") == [bobs]
    assert store.verify(device) == "alice-pc"


# --- the routes --------------------------------------------------------------


@pytest.mark.parametrize(
    ("method", "path"),
    [
        ("GET", "/stream/hosts"),
        ("POST", "/stream/hosts"),
        ("DELETE", "/stream/hosts/desk"),
        ("GET", "/stream/sessions"),
        ("POST", "/stream/sessions"),
        ("DELETE", "/stream/sessions/alice-stream-abcdef"),
        ("GET", "/stream/play/desk/reach"),
        ("GET", "/stream/play/-/ticket"),
    ],
)
def test_without_the_grant_every_stream_route_is_a_403_that_says_how(url, held, method, path):
    body = json.dumps(DESK).encode() if method == "POST" and path == "/stream/hosts" else None
    status, reply = call(url, path, held["alice-pc"], method, body)
    assert status == 403
    assert "gotg admin stream grant alice" in reply["error"]


def test_with_it_every_device_of_that_user_streams(url, held):
    assert call(url, "/stream/hosts", held["dscrawford-wolf"], "POST", json.dumps(DESK).encode())[0] == 200
    status, reply = call(url, "/stream/hosts", held["dscrawford-pc"])
    assert status == 200 and [h["name"] for h in reply["hosts"]] == ["desk"]
    status, minted = call(url, "/stream/sessions", held["dscrawford-wolf"], "POST")
    assert status == 200 and minted["user"] == "dscrawford"


def test_an_ungranted_user_does_not_see_the_cluster_hosts(url, held):
    assert call(url, "/stream/hosts", STREAM, "POST", json.dumps({**DESK, "name": "node3"}).encode())[0] == 200
    assert call(url, "/stream/hosts", held["alice-pc"])[0] == 403
    assert [h["name"] for h in call(url, "/stream/hosts", held["dscrawford-pc"])[1]["hosts"]] == ["node3"]


def test_the_admin_grants_and_revokes_on_the_wire(url, held, store):
    alice = held["alice-pc"]
    assert call(url, "/admin/grants/stream/alice", ADMIN, "PUT") == (
        200,
        {"user": "alice", "grant": "stream", "held": True, "changed": True},
    )
    assert call(url, "/stream/hosts", alice)[0] == 200
    minted = call(url, "/stream/sessions", alice, "POST")[1]["name"]
    users = [g["user"] for g in call(url, "/admin/grants", ADMIN)[1]["grants"]]
    assert users == ["alice", "dscrawford"]

    assert call(url, "/admin/grants/stream/alice", ADMIN, "DELETE")[1]["changed"] is True
    assert call(url, "/stream/hosts", alice)[0] == 403
    assert minted not in store.stream_sessions("alice")
    assert call(url, "/admin/grants/stream/alice", ADMIN, "DELETE")[1]["changed"] is False


def test_only_the_admin_grants(url, held):
    assert call(url, "/admin/grants/stream/alice", held["dscrawford-pc"], "PUT")[0] == 403
    assert call(url, "/admin/grants", held["dscrawford-pc"])[0] == 403


@pytest.mark.parametrize(
    ("method", "path", "status"),
    [
        ("PUT", "/admin/grants/admin/alice", 400),
        ("PUT", "/admin/grants/stream/stream", 400),
        ("PUT", "/admin/grants/stream/Not!A-User", 400),
        ("POST", "/admin/grants/stream/alice", 405),
        ("POST", "/admin/grants", 405),
        ("GET", "/admin/grants/stream", 404),
    ],
)
def test_admin_grant_shapes(url, method, path, status):
    assert call(url, path, ADMIN, method)[0] == status


def test_the_stream_token_is_not_a_user_and_needs_no_grant(url):
    assert call(url, "/stream/hosts", STREAM)[0] == 200


def test_whoami_says_whether_this_user_may_stream(url, held):
    assert call(url, "/auth/whoami", held["dscrawford-pc"])[1]["stream"] is True
    assert call(url, "/auth/whoami", held["alice-pc"])[1]["stream"] is False


def test_legacy_streams_only_with_its_users_grant(tmp_path, store):
    hosts = HostStore(db=tmp_path / "hosts.db")
    config = Config(token="client-token", legacy_user="daniel")
    with serve(config, token_store=store, hosts=hosts) as server:
        assert call(server.url, "/stream/hosts", "client-token")[0] == 403
        assert call(server.url, "/auth/whoami", "client-token")[1]["stream"] is False
        store.grant("daniel", "stream")
        assert call(server.url, "/stream/hosts", "client-token")[0] == 200
        assert call(server.url, "/auth/whoami", "client-token")[1]["stream"] is True


def test_a_deployment_with_no_grants_streams_for_nobody(tmp_path):
    hosts = HostStore(db=tmp_path / "hosts.db")
    with serve(Config(token="client-token", legacy_user="daniel"), hosts=hosts) as server:
        assert call(server.url, "/stream/hosts", "client-token")[0] == 503
        assert call(server.url, "/auth/whoami", "client-token")[1]["stream"] is False
