"""A streamed session's own token: `<user>-stream-<id>`, minted for the caller's user only."""

from __future__ import annotations

import json
import threading

import pytest
from harness import CLIENT_TOKEN, send, serve

from gotg.service.app import Config
from gotg.tokens import (
    MAX_STREAM_SESSIONS,
    NAME_RE,
    STREAM_SESSION_TTL,
    TokenStore,
    TooManySessions,
    is_stream_session,
    stream_session_name,
)

ADMIN = "admin-token"
STREAM = "stream-token"
INDEXER = "index-token"
# user_slug's longest: 20 characters, which `-stream-` and six hex overflow.
LONG = "a" * 20


@pytest.fixture
def store(tmp_path):
    return TokenStore(db=tmp_path / "tokens.db")


@pytest.fixture
def people(store):
    for user in ("alice", "bob", LONG):
        store.grant(user, "stream")
    return {
        "alice-host": store.claim(store.mint_invite("alice-host"))[1],
        "bob-host": store.claim(store.mint_invite("bob-host"))[1],
        "long": store.issue(f"{LONG}-host", LONG),
    }


@pytest.fixture
def url(store, people):
    config = Config(token=CLIENT_TOKEN, admin_token=ADMIN, stream_token=STREAM, index_token=INDEXER)
    with serve(config, token_store=store) as server:
        yield server.url


def mint(url, token):
    status, _, body = send(f"{url}/stream/sessions", method="POST", token=token)
    return status, json.loads(body)


def revoke(url, name, token):
    status, _, body = send(f"{url}/stream/sessions/{name}", method="DELETE", token=token)
    return status, json.loads(body)


def test_a_session_token_is_the_callers_user_and_works_as_one(url, store, people):
    status, answer = mint(url, people["alice-host"])
    assert status == 200
    assert answer["user"] == "alice"
    assert answer["name"].startswith("alice-stream-") and is_stream_session(answer["name"])
    assert store.user_for(store.verify(answer["token"])) == "alice"
    # Listed like any device, with an expiry.
    (row,) = [t for t in store.tokens() if t["name"] == answer["name"]]
    assert row["user"] == "alice"
    assert row["expires_at"] - row["created_at"] == STREAM_SESSION_TTL


def test_the_longest_user_a_sign_in_makes_still_gets_a_session(url, store, people):
    status, answer = mint(url, people["long"])
    assert status == 200, answer
    assert NAME_RE.match(answer["name"]) and is_stream_session(answer["name"])
    assert store.user_for(answer["name"]) == LONG


@pytest.mark.parametrize("user", ["a", "alice", "a" * 20, "a" * 32])
def test_a_session_name_always_fits(user):
    name = stream_session_name(user, "0a1b2c")
    assert NAME_RE.match(name) and name.endswith("-stream-0a1b2c")


def test_revoking_a_session_ends_its_token_and_only_its_own(url, store, people):
    first, second = mint(url, people["alice-host"])[1], mint(url, people["alice-host"])[1]
    assert revoke(url, first["name"], people["alice-host"]) == (200, {"revoked": first["name"]})
    assert store.verify(first["token"]) is None
    assert store.verify(second["token"]) == second["name"]
    assert store.verify(people["alice-host"]) == "alice-host"


def test_nobody_revokes_another_persons_session(url, store, people):
    alices = mint(url, people["alice-host"])[1]
    status, _ = revoke(url, alices["name"], people["bob-host"])
    assert status == 404
    assert store.verify(alices["token"]) == alices["name"]


def test_a_device_token_is_not_a_session_and_cannot_be_revoked_here(url, store, people):
    assert revoke(url, "alice-host", people["alice-host"])[0] == 404
    assert store.verify(people["alice-host"]) == "alice-host"


@pytest.mark.parametrize("token", [STREAM, ADMIN, INDEXER, CLIENT_TOKEN], ids=["stream", "admin", "indexer", "legacy"])
def test_a_token_with_no_person_behind_it_mints_nothing(url, store, token):
    status, _, _ = send(f"{url}/stream/sessions", method="POST", token=token)
    assert status in (401, 403)
    assert not [t for t in store.tokens() if is_stream_session(t["name"])]


def test_a_session_token_cannot_mint_another(url, people):
    session = mint(url, people["alice-host"])[1]
    status, _ = mint(url, session["token"])
    assert status == 403


def test_live_sessions_are_capped_per_user(url, people):
    for _ in range(MAX_STREAM_SESSIONS):
        assert mint(url, people["alice-host"])[0] == 200
    status, answer = mint(url, people["alice-host"])
    assert status == 429 and "alice" in answer["error"]
    # Somebody else's cap is their own.
    assert mint(url, people["bob-host"])[0] == 200


def test_ending_a_session_frees_its_place(url, people):
    names = [mint(url, people["alice-host"])[1]["name"] for _ in range(MAX_STREAM_SESSIONS)]
    revoke(url, names[0], people["alice-host"])
    assert mint(url, people["alice-host"])[0] == 200


def test_an_expired_session_frees_its_place(store):
    for _ in range(MAX_STREAM_SESSIONS):
        store.issue_stream_session("alice", ttl=-1)
    assert store.stream_sessions("alice") == []
    store.issue_stream_session("alice")


def test_sessions_starting_together_cannot_pass_the_cap(store):
    results: list[object] = []

    def start():
        try:
            results.append(store.issue_stream_session("alice"))
        except TooManySessions as error:
            results.append(error)

    threads = [threading.Thread(target=start) for _ in range(MAX_STREAM_SESSIONS + 4)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    assert len(store.stream_sessions("alice")) == MAX_STREAM_SESSIONS
    assert sum(isinstance(r, TooManySessions) for r in results) == 4


def test_a_host_lists_its_users_live_sessions_and_nobody_elses(url, people):
    first, second = mint(url, people["alice-host"])[1], mint(url, people["alice-host"])[1]
    mint(url, people["bob-host"])
    revoke(url, first["name"], people["alice-host"])
    status, _, body = send(f"{url}/stream/sessions", token=people["alice-host"])
    assert status == 200 and json.loads(body) == {"sessions": [second["name"]]}


@pytest.mark.parametrize("method", ["PUT"])
def test_other_methods_are_refused(url, people, method):
    status, _, _ = send(
        f"{url}/stream/sessions", method=method, token=people["alice-host"], body=b"" if method == "PUT" else None
    )
    assert status == 405


def test_the_hosts_route_is_untouched(url, people):
    status, _, body = send(f"{url}/stream/hosts", token=people["alice-host"])
    # This harness runs no hosts store: the registry's own answer, not ours.
    assert status == 503 and b"hosts" in body
