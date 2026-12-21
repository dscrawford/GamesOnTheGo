"""Registry v2, per-game requests and the host inbox (docs/streaming-per-game.md §2-§4)."""

from __future__ import annotations

import hashlib
import json
import sqlite3
import threading
import time

import pytest
from harness import FakeClock, send, serve
from test_stream_hosts import ADMIN, DESK, STREAM

from gotg.hosts import TTL, HostStore, games_hash
from gotg.service.app import Config
from gotg.stream_requests import UNCLAIMED
from gotg.tokens import TokenStore

ZELDA = "n64/usa.the_legend_of_zelda"
MARIO = "n64/usa.super_mario_64"
DESK2 = {**DESK, "platforms": ["n64", "gamecube"], "games_hash": "", "protocol": 1, "busy": ""}
V1_FIELDS = {
    "name", "backend", "address", "addresses", "port", "gpu", "capacity", "gate",
    "owner", "shared", "registered_at", "last_seen", "expires_at",
}  # fmt: skip


@pytest.fixture
def clock():
    return FakeClock(1_000_000)


@pytest.fixture
def hosts(tmp_path, clock):
    return HostStore(db=tmp_path / "hosts.db", clock=clock)


@pytest.fixture
def people(tmp_path):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    held = {
        name: tokens.claim(tokens.mint_invite(name))[1] for name in ("alice-deck", "alice-pc", "bob-pc", "carol-pc")
    }
    tokens.grant("alice", "stream")
    tokens.grant("bob", "stream")
    return tokens, held


@pytest.fixture
def tok(people):
    return people[1]


@pytest.fixture
def svc(hosts, people):
    config = Config(token="client-token", admin_token=ADMIN, stream_token=STREAM)
    with serve(config, hosts=hosts, token_store=people[0]) as server:
        yield server


def call(svc, method, path, token, body=None):
    raw = None if body is None else json.dumps(body).encode()
    status, _, out = send(f"{svc.url}{path}", method=method, body=raw, token=token, timeout=40)
    return status, json.loads(out) if out else None


def beat(svc, token, host=DESK2):
    return call(svc, "POST", "/stream/hosts", token, host)


def ask(svc, token, game=ZELDA, host="desk", **more):
    return call(svc, "POST", "/stream/requests", token, {"host": host, "game": game, "client": "deck", **more})


# Registry v2


def test_a_bare_listing_is_still_v1_to_the_letter(svc, tok):
    beat(svc, tok["alice-pc"])
    status, listed = call(svc, "GET", "/stream/hosts", tok["alice-deck"])
    assert status == 200 and listed["version"] == 1
    (record,) = listed["hosts"]
    assert set(record) == V1_FIELDS


def test_a_v1_beat_answers_as_before_and_reads_back_as_no_games(svc, tok):
    status, record = beat(svc, tok["alice-pc"], DESK)
    assert status == 200 and set(record) == V1_FIELDS
    _, listed = call(svc, "GET", "/stream/hosts?version=2", tok["alice-pc"])
    assert listed["version"] == 2
    (host,) = listed["hosts"]
    assert (host["platforms"], host["protocol"], host["busy"], host["games_hash"]) == ([], 0, "", "")


def test_a_v2_beat_is_read_back_and_a_later_v1_beat_clears_it(svc, tok):
    status, record = beat(svc, tok["alice-pc"], {**DESK2, "busy": "playing locally"})
    assert status == 200
    assert record["platforms"] == ["n64", "gamecube"] and record["protocol"] == 1
    assert record["busy"] == "playing locally" and "games" not in record
    beat(svc, tok["alice-pc"], DESK)
    _, listed = call(svc, "GET", "/stream/hosts?version=2", tok["alice-pc"])
    assert listed["hosts"][0]["protocol"] == 0


def test_the_games_hash_is_the_documented_one():
    keys = [MARIO, ZELDA, MARIO]
    text = "".join(f"{k}\n" for k in sorted(set(keys)))
    assert games_hash(keys) == hashlib.sha256(text.encode()).hexdigest()
    assert games_hash([]) == hashlib.sha256(b"").hexdigest()


def test_a_beat_says_when_the_games_are_stale_and_a_put_makes_them_current(svc, tok):
    digest = games_hash([ZELDA, MARIO])
    _, record = beat(svc, tok["alice-pc"], {**DESK2, "games_hash": digest})
    assert record["games"] == "stale"
    status, put = call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], {"games": [ZELDA, MARIO, ZELDA]})
    assert status == 200 and put == {"name": "desk", "games": 2, "games_hash": digest}
    assert beat(svc, tok["alice-pc"], {**DESK2, "games_hash": digest})[1]["games"] == "current"
    assert beat(svc, tok["alice-pc"], {**DESK2, "games_hash": games_hash([ZELDA])})[1]["games"] == "stale"


def test_asking_about_a_game_says_installed_and_runnable_per_host(svc, tok):
    beat(svc, tok["alice-pc"])
    beat(svc, tok["alice-pc"], {**DESK, "name": "old"})
    beat(svc, STREAM, {**DESK2, "name": "gpu-node", "backend": "wolf", "platforms": ["n64"]})
    call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], {"games": [ZELDA]})
    _, listed = call(svc, "GET", f"/stream/hosts?game={ZELDA}", tok["alice-deck"])
    assert listed["version"] == 2
    assert {h["name"]: h["game"] for h in listed["hosts"]} == {
        "desk": {"installed": True, "runnable": True, "variant": "", "installed_variants": [""]},
        "old": {"installed": False, "runnable": False, "variant": "", "installed_variants": []},
        "gpu-node": {"installed": False, "runnable": True, "variant": "", "installed_variants": []},
    }
    _, listed = call(svc, "GET", "/stream/hosts?game=switch/usa.zelda_botw", tok["alice-deck"])
    assert {h["name"]: h["game"]["runnable"] for h in listed["hosts"]}["desk"] is False
    assert call(svc, "GET", "/stream/hosts?game=zelda", tok["alice-deck"])[0] == 400


GTA = "xboxseries/world.grand_theft_auto_vi"


def test_a_mod_only_install_is_not_the_plain_game(svc, tok):
    beat(svc, tok["alice-pc"], {**DESK2, "platforms": ["xboxseries"]})
    builds = [f"{GTA}.larp", f"{GTA}.vodka", "xboxseries/world.grand_theft_auto_v"]
    assert call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], {"games": builds})[0] == 200
    _, plain = call(svc, "GET", f"/stream/hosts?game={GTA}", tok["alice-deck"])
    assert plain["hosts"][0]["game"] == {
        "installed": False, "runnable": True, "variant": "", "installed_variants": ["larp", "vodka"],
    }  # fmt: skip
    _, vodka = call(svc, "GET", f"/stream/hosts?game={GTA}&variant=vodka", tok["alice-deck"])
    assert vodka["hosts"][0]["game"]["installed"] is True
    _, other = call(svc, "GET", f"/stream/hosts?game={GTA}&variant=hd", tok["alice-deck"])
    assert other["hosts"][0]["game"]["installed"] is False
    # GTA V is not one of GTA VI's builds, nor GTA VI one of its.
    _, five = call(svc, "GET", "/stream/hosts?game=xboxseries/world.grand_theft_auto_v", tok["alice-deck"])
    assert five["hosts"][0]["game"]["installed_variants"] == [""]


@pytest.mark.parametrize("query", [f"game={GTA}&variant=Vodka", f"game={GTA}&variant=a.b", "variant=vodka"])
def test_a_bad_variant_question_is_a_400(svc, tok, query):
    beat(svc, tok["alice-pc"])
    assert call(svc, "GET", f"/stream/hosts?{query}", tok["alice-deck"])[0] == 400


def test_a_request_carries_its_variant_and_an_empty_one_is_none(svc, tok):
    beat(svc, tok["alice-pc"], {**DESK2, "platforms": ["xboxseries"]})
    _, made = call(
        svc,
        "POST",
        "/stream/requests",
        tok["alice-deck"],
        {"host": "desk", "game": GTA, "client": "web", "variant": "vodka"},
    )
    assert made["variant"] == "vodka"
    call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})
    _, made = call(
        svc,
        "POST",
        "/stream/requests",
        tok["alice-deck"],
        {"host": "desk", "game": GTA, "client": "web", "variant": ""},
    )
    assert made["variant"] is None


def test_games_are_only_your_own_live_hosts_and_go_with_them(svc, tok, clock):
    assert call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], {"games": [ZELDA]})[0] == 404
    beat(svc, tok["alice-pc"])
    assert call(svc, "PUT", "/stream/hosts/desk/games", tok["bob-pc"], {"games": [ZELDA]})[0] == 404
    assert call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], {"games": [ZELDA]})[0] == 200
    clock.now += TTL + 1
    beat(svc, tok["alice-pc"])
    _, listed = call(svc, "GET", f"/stream/hosts?game={ZELDA}", tok["alice-pc"])
    assert listed["hosts"][0]["game"]["installed"] is False


@pytest.mark.parametrize(
    "body",
    [
        {"games": "n64/x"},
        {"games": ["zelda"]},
        {"games": [1]},
        [],
        {"games": ["N64/usa.x"]},
        {"games": ["n64/usa.x.Hd"]},
        {"games": ["n64/usa.x.hd.more"]},
        {"games": ["n64/usa.x."]},
    ],
)
def test_a_bad_games_list_is_a_400(svc, tok, body):
    beat(svc, tok["alice-pc"])
    assert call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], body)[0] == 400


def test_a_long_games_list_fits(svc, tok):
    beat(svc, tok["alice-pc"])
    games = [f"n64/usa.game_{i:05d}_with_a_long_title_here" for i in range(5000)]
    assert call(svc, "PUT", "/stream/hosts/desk/games", tok["alice-pc"], {"games": games})[1]["games"] == 5000


@pytest.mark.parametrize(
    ("change", "says"),
    [
        ({"platforms": "n64"}, "platforms"),
        ({"platforms": ["N64"]}, "platforms"),
        ({"games_hash": "abc"}, "games_hash"),
        ({"protocol": -1}, "protocol"),
        ({"protocol": True}, "protocol"),
        ({"busy": "x" * 65}, "busy"),
        ({"busy": "a\nb"}, "busy"),
        ({"builds_on_play": 1}, "builds_on_play"),
    ],
)
def test_a_bad_v2_field_is_a_400_naming_it(svc, tok, change, says):
    status, body = beat(svc, tok["alice-pc"], {**DESK2, **change})
    assert status == 400 and says in body["error"]


def test_a_v1_registry_gains_the_v2_columns(tmp_path):
    db = tmp_path / "hosts.db"
    old = sqlite3.connect(db)
    old.execute(
        "CREATE TABLE hosts (owner TEXT NOT NULL, name TEXT NOT NULL, backend TEXT NOT NULL, address TEXT NOT NULL,"
        " port INTEGER NOT NULL, gpu TEXT NOT NULL, capacity INTEGER NOT NULL, registered_at INTEGER NOT NULL,"
        " last_seen INTEGER NOT NULL, gate INTEGER NOT NULL DEFAULT 48100, PRIMARY KEY (owner, name))"
    )
    old.execute("INSERT INTO hosts VALUES ('alice', 'desk', 'sunshine', '10.0.0.2', 47989, '', 1, 0, 2000000000, 1)")
    old.commit()
    old.close()
    (host,) = HostStore(db=db).visible("alice", v2=True)
    assert (host["platforms"], host["protocol"], host["builds_on_play"]) == ([], 0, False)


def test_a_host_whose_first_play_builds_streams_a_game_it_lacks(svc, tok):
    # The cluster pod: nothing installed, `builds_on_play`; the chooser posts a stream, not an install.
    assert beat(svc, tok["alice-pc"], {**DESK2, "builds_on_play": True})[0] == 200
    _, listed = call(svc, "GET", f"/stream/hosts?game={ZELDA}", tok["alice-deck"])
    (desk,) = listed["hosts"]
    assert desk["builds_on_play"] is True and desk["game"]["installed"] is False and desk["game"]["runnable"] is True
    status, made = ask(svc, tok["alice-deck"])
    assert status == 200 and made["install"] is False
    status, claimed = call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})
    assert status == 200 and claimed["id"] == made["id"]
    beat(svc, tok["alice-pc"], DESK2)
    _, listed = call(svc, "GET", "/stream/hosts?version=2", tok["alice-pc"])
    assert listed["hosts"][0]["builds_on_play"] is False


# Requests


def test_a_request_is_claimed_played_and_ended(svc, tok):
    beat(svc, tok["alice-pc"])
    status, made = ask(svc, tok["alice-deck"], variant="hd", version="1.0")
    assert status == 200 and made["app"] == "GOTG game" and made["state"] == "pending"
    assert made["expires_at"] == made["created_at"] + UNCLAIMED
    status, claimed = call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})
    assert status == 200 and claimed["id"] == made["id"] and claimed["state"] == "claimed"
    assert (claimed["game"], claimed["variant"], claimed["version"], claimed["client"]) == (ZELDA, "hd", "1.0", "deck")
    assert call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})[0] == 404
    path = f"/stream/requests/{made['id']}"
    assert call(svc, "POST", path, tok["alice-pc"], {"state": "playing"})[1]["state"] == "playing"
    assert call(svc, "POST", path, tok["alice-pc"], {"state": "ended", "reason": "game quit"})[0] == 200
    _, seen = call(svc, "GET", path, tok["alice-deck"])
    assert (seen["state"], seen["reason"]) == ("ended", "game quit")


def test_a_reconnecting_client_asks_its_host_to_hold_the_game(svc, tok, clock):
    beat(svc, tok["alice-pc"])
    made = ask(svc, tok["alice-deck"])[1]
    assert made["hold_until"] == 0
    path = f"/stream/requests/{made['id']}"
    assert call(svc, "POST", path, tok["alice-deck"], {"hold": 10})[0] == 409
    call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})
    call(svc, "POST", path, tok["alice-pc"], {"state": "playing"})
    status, held = call(svc, "POST", path, tok["alice-deck"], {"hold": 20})
    assert status == 200 and held["hold_until"] == int(clock.now) + 20 and held["state"] == "playing"
    assert call(svc, "GET", path, tok["alice-pc"])[1]["hold_until"] == int(clock.now) + 20
    assert call(svc, "POST", path, tok["alice-deck"], {"hold": 0})[1]["hold_until"] == 0
    assert call(svc, "POST", path, tok["bob-pc"], {"hold": 5})[0] == 404


@pytest.mark.parametrize("hold", [31, -1, "5", True, 2.5, None])
def test_a_hold_is_whole_seconds_up_to_thirty(svc, tok, hold):
    beat(svc, tok["alice-pc"])
    path = f"/stream/requests/{ask(svc, tok['alice-deck'])[1]['id']}"
    call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})
    assert call(svc, "POST", path, tok["alice-deck"], {"hold": hold})[0] == 400


def test_a_registry_from_before_holds_gains_the_column(tmp_path, clock):
    db = tmp_path / "hosts.db"
    with sqlite3.connect(db) as old:
        old.execute(
            "CREATE TABLE stream_requests (id TEXT PRIMARY KEY, user TEXT NOT NULL, host_owner TEXT NOT NULL,"
            " host TEXT NOT NULL, game TEXT NOT NULL, variant TEXT, version TEXT, client TEXT NOT NULL,"
            " install INTEGER NOT NULL, state TEXT NOT NULL, reason TEXT NOT NULL DEFAULT '',"
            " created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)"
        )
    store = HostStore(db=db, clock=clock)
    assert store.requests.create("alice", "alice", "desk", ZELDA, "deck")["hold_until"] == 0


def test_the_oldest_request_is_claimed_first(svc, tok, clock):
    beat(svc, tok["alice-pc"])
    first = ask(svc, tok["alice-deck"])[1]
    clock.now += 1
    ask(svc, tok["alice-deck"], game=MARIO)
    assert call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})[1]["id"] == first["id"]


def test_an_unclaimed_request_lapses_as_refused(svc, tok, clock):
    beat(svc, tok["alice-pc"])
    made = ask(svc, tok["alice-deck"])[1]
    clock.now += UNCLAIMED + 1
    assert call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})[0] == 404
    _, seen = call(svc, "GET", f"/stream/requests/{made['id']}", tok["alice-deck"])
    assert seen["state"] == "refused" and "60 s" in seen["reason"]


def test_states_only_go_forward(svc, tok):
    beat(svc, tok["alice-pc"])
    path = f"/stream/requests/{ask(svc, tok['alice-deck'])[1]['id']}"
    assert call(svc, "POST", path, tok["alice-pc"], {"state": "playing"})[0] == 409
    assert call(svc, "POST", path, tok["alice-pc"], {"state": "bogus"})[0] == 400
    assert call(svc, "POST", path, tok["alice-deck"], {"state": "ended", "reason": "cancelled"})[0] == 200
    assert call(svc, "POST", path, tok["alice-pc"], {"state": "playing"})[0] == 409


def test_a_request_is_nobody_elses(svc, tok):
    beat(svc, tok["alice-pc"])
    beat(svc, tok["bob-pc"])
    assert ask(svc, tok["bob-pc"], host="nowhere")[0] == 404
    made = ask(svc, tok["alice-deck"])[1]
    assert call(svc, "GET", f"/stream/requests/{made['id']}", tok["bob-pc"])[0] == 404
    assert call(svc, "POST", f"/stream/requests/{made['id']}", tok["bob-pc"], {"state": "ended"})[0] == 404
    assert call(svc, "POST", "/stream/requests/claim", tok["bob-pc"], {"host": "desk"})[0] == 404
    assert call(svc, "GET", "/stream/requests/0123456789abcdef", tok["alice-deck"])[0] == 404
    assert call(svc, "POST", "/stream/requests", tok["carol-pc"], {"host": "desk"})[0] == 403
    assert call(svc, "POST", "/stream/requests", STREAM, {"host": "desk"})[0] == 403


def test_a_host_that_cannot_take_it_says_why(svc, tok):
    beat(svc, tok["alice-pc"], DESK)
    status, body = ask(svc, tok["alice-deck"])
    assert status == 409 and "takes no per-game requests" in body["error"]
    beat(svc, tok["alice-pc"])
    status, body = ask(svc, tok["alice-deck"], game="switch/usa.zelda_botw")
    assert status == 409 and "does not run switch" in body["error"]
    beat(svc, tok["alice-pc"], {**DESK2, "busy": "streaming n64/usa.super_mario_64"})
    status, body = ask(svc, tok["alice-deck"])
    assert status == 409 and body["error"] == "desk is busy: streaming n64/usa.super_mario_64"


@pytest.mark.parametrize(
    "body",
    [
        {"host": "desk", "game": "zelda", "client": "deck"},
        {"host": "Desk", "game": ZELDA, "client": "deck"},
        {"host": "desk", "game": ZELDA},
        {"host": "desk", "game": ZELDA, "client": "deck", "install": "yes"},
        {"host": "desk", "game": ZELDA, "client": "deck", "variant": "x" * 65},
        [],
    ],
)
def test_a_bad_request_is_a_400(svc, tok, body):
    beat(svc, tok["alice-pc"])
    assert call(svc, "POST", "/stream/requests", tok["alice-deck"], body)[0] == 400


def test_a_user_holds_only_so_many_waiting_requests(svc, tok):
    beat(svc, tok["alice-pc"])
    assert all(ask(svc, tok["alice-deck"])[0] == 200 for _ in range(8))
    assert ask(svc, tok["alice-deck"])[0] == 429


def test_the_cluster_token_claims_on_its_shared_host_for_whoever_asked(svc, tok):
    beat(svc, STREAM, {**DESK2, "name": "gpu-node", "backend": "wolf"})
    made = ask(svc, tok["bob-pc"], host="gpu-node")[1]
    status, claimed = call(svc, "POST", "/stream/requests/claim", STREAM, {"host": "gpu-node"})
    assert status == 200 and claimed["id"] == made["id"] and claimed["user"] == "bob"
    path = f"/stream/requests/{made['id']}"
    assert call(svc, "POST", path, STREAM, {"state": "playing"})[0] == 200


# The inbox


def test_a_pin_reaches_the_host_once(svc, tok):
    beat(svc, tok["alice-pc"])
    status, left = call(svc, "POST", "/stream/hosts/desk/pair", tok["alice-deck"], {"pin": "1234", "client": "deck"})
    assert status == 200 and left["host"] == "desk"
    _, inbox = call(svc, "GET", "/stream/hosts/desk/inbox?wait=0", tok["alice-pc"])
    assert [(p["pin"], p["client"]) for p in inbox["pair"]] == [("1234", "deck")] and inbox["install"] == []
    assert call(svc, "GET", "/stream/hosts/desk/inbox?wait=0", tok["alice-pc"])[1] == {"pair": [], "install": []}


def test_a_pin_is_checked_and_only_for_your_own_host(svc, tok, clock):
    beat(svc, tok["alice-pc"])
    pair = "/stream/hosts/desk/pair"
    assert call(svc, "POST", pair, tok["bob-pc"], {"pin": "1234", "client": "x"})[0] == 404
    assert call(svc, "POST", pair, tok["alice-deck"], {"pin": "12345", "client": "deck"})[0] == 400
    assert call(svc, "POST", pair, tok["alice-deck"], {"pin": 1234, "client": "deck"})[0] == 400
    assert call(svc, "POST", pair, tok["alice-deck"], {"pin": "1234"})[0] == 400
    assert call(svc, "POST", pair, STREAM, {"pin": "1234", "client": "x"})[0] == 403
    assert call(svc, "GET", pair, tok["alice-deck"])[0] == 405
    call(svc, "POST", pair, tok["alice-deck"], {"pin": "1234", "client": "deck"})
    clock.now += 61
    assert call(svc, "GET", "/stream/hosts/desk/inbox?wait=0", tok["alice-pc"])[1]["pair"] == []


def test_an_install_comes_through_the_inbox_and_not_a_claim(svc, tok):
    beat(svc, tok["alice-pc"], {**DESK2, "busy": "streaming n64/usa.super_mario_64"})
    status, made = ask(svc, tok["alice-deck"], install=True)
    assert status == 200 and made["install"] is True
    assert call(svc, "POST", "/stream/requests/claim", tok["alice-pc"], {"host": "desk"})[0] == 404
    (got,) = call(svc, "GET", "/stream/hosts/desk/inbox?wait=0", tok["alice-pc"])[1]["install"]
    assert got["id"] == made["id"] and got["state"] == "claimed"
    path = f"/stream/requests/{made['id']}"
    assert call(svc, "POST", path, tok["alice-pc"], {"state": "claimed", "reason": "installing 40%"})[0] == 200
    assert call(svc, "GET", path, tok["alice-deck"])[1]["reason"] == "installing 40%"


def by_cookie(svc, method, path, token, body=None, origin=None):
    """A call from the website: the session cookie is the credential, no bearer."""
    headers = {"Cookie": f"gotg_session={token}", "Content-Type": "application/json"}
    if origin:
        headers["Origin"] = origin
    raw = None if body is None else json.dumps(body).encode()
    status, _, out = send(f"{svc.url}{path}", method=method, token=None, body=raw, headers=headers)
    return status, json.loads(out) if out else None


def test_the_website_asks_its_own_host_to_install_and_reads_how_it_goes(svc, tok):
    beat(svc, tok["alice-pc"])
    asked = {"host": "desk", "game": ZELDA, "client": "browser", "install": True}
    status, made = by_cookie(svc, "POST", "/stream/requests", tok["alice-deck"], asked, origin=svc.url)
    assert status == 200 and (made["user"], made["install"], made["client"]) == ("alice", True, "browser")
    (got,) = call(svc, "GET", "/stream/hosts/desk/inbox?wait=0", tok["alice-pc"])[1]["install"]
    assert got["id"] == made["id"]
    path = f"/stream/requests/{made['id']}"
    call(svc, "POST", path, tok["alice-pc"], {"state": "claimed", "reason": "downloading 45% · 1.2 GB of 2.6 GB"})
    status, seen = by_cookie(svc, "GET", path, tok["alice-deck"])
    assert (status, seen["state"], seen["reason"]) == (200, "claimed", "downloading 45% · 1.2 GB of 2.6 GB")
    call(svc, "POST", path, tok["alice-pc"], {"state": "ended", "reason": "installed on desk"})
    assert by_cookie(svc, "GET", path, tok["alice-deck"])[1]["state"] == "ended"


def test_a_website_install_reaches_only_the_sessions_own_hosts_and_requests(svc, tok):
    beat(svc, tok["alice-pc"])
    asked = {"host": "desk", "game": ZELDA, "client": "browser", "install": True}
    # Bob's session cannot ask alice's desk, nor read alice's request.
    status, said = by_cookie(svc, "POST", "/stream/requests", tok["bob-pc"], asked)
    assert status == 404 and "no live host of yours" in said["error"]
    made = by_cookie(svc, "POST", "/stream/requests", tok["alice-deck"], asked)[1]
    assert by_cookie(svc, "GET", f"/stream/requests/{made['id']}", tok["bob-pc"])[0] == 404
    # A session without the stream grant asks nothing; a page on another origin is refused.
    assert by_cookie(svc, "POST", "/stream/requests", tok["carol-pc"], asked)[0] == 403
    status, _ = by_cookie(svc, "POST", "/stream/requests", tok["alice-deck"], asked, origin="https://evil.test")
    assert status == 403
    assert len(call(svc, "GET", "/stream/hosts/desk/inbox?wait=0", tok["alice-pc"])[1]["install"]) == 1


class Watched(threading.Condition):
    """The inbox's condition, telling the test when a poller is parked on it."""

    def __init__(self):
        super().__init__()
        self.waiting = threading.Event()

    def wait(self, timeout=None):
        self.waiting.set()
        return super().wait(timeout)


def parked(hosts: HostStore) -> Watched:
    hosts.requests._arrived = Watched()
    return hosts.requests._arrived


def test_the_inbox_waits_and_wakes_when_something_arrives(svc, hosts, tok):
    beat(svc, tok["alice-pc"])
    arrived = parked(hosts)
    answer = {}

    def poll():
        answer["got"] = call(svc, "GET", "/stream/hosts/desk/inbox?wait=10", tok["alice-pc"])

    poller = threading.Thread(target=poll)
    poller.start()
    assert arrived.waiting.wait(10), "the poller never parked on the inbox"
    assert "got" not in answer
    call(svc, "POST", "/stream/hosts/desk/pair", tok["alice-deck"], {"pin": "4321", "client": "deck"})
    poller.join(10)
    assert answer["got"][1]["pair"][0]["pin"] == "4321"


def test_the_inbox_sees_what_another_process_wrote(hosts, tmp_path, clock):
    other = HostStore(db=hosts.db, clock=clock)
    arrived = parked(hosts)
    answer = {}
    poller = threading.Thread(target=lambda: answer.update(got=hosts.requests.inbox("desk", 10, user="alice")))
    poller.start()
    assert arrived.waiting.wait(10), "the poller never parked on the inbox"
    # Another process's write wakes nobody here: the poller finds it on its next recheck.
    other.requests.pair("alice", "alice", "desk", "1111", "deck")
    poller.join(10)
    assert answer["got"]["pair"][0]["pin"] == "1111"


def test_an_empty_inbox_answers_empty_after_the_wait(svc, tok):
    started = time.monotonic()
    assert call(svc, "GET", "/stream/hosts/desk/inbox?wait=0.2", tok["alice-pc"])[1] == {"pair": [], "install": []}
    # A real wait: only its lower bound is the contract, the upper one is the machine's load.
    assert time.monotonic() - started >= 0.2
    assert call(svc, "GET", "/stream/hosts/desk/inbox?wait=26", tok["alice-pc"])[0] == 400
    assert call(svc, "GET", "/stream/hosts/desk/inbox?wait=soon", tok["alice-pc"])[0] == 400
    assert call(svc, "POST", "/stream/hosts/desk/inbox", tok["alice-pc"], {})[0] == 405
    assert call(svc, "GET", "/stream/hosts/desk/inbox", tok["carol-pc"])[0] == 403
