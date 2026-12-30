"""Each user's play history: noted by `gotg play`, browser play and stream requests; read newest first."""

from __future__ import annotations

import json
from pathlib import Path

import pytest
from harness import FakeClock, send, serve
from test_stream_hosts import ADMIN, STREAM

from gotg.played import PlayedStore, from_saves, game_of_attr
from gotg.saves import SavesStore
from gotg.service.app import Config
from gotg.service.play_page import save_attr
from gotg.tokens import TokenStore


@pytest.fixture
def clock():
    return FakeClock(1_000_000)


@pytest.fixture
def played(tmp_path, clock):
    return PlayedStore(db=tmp_path / "played.db", clock=clock)


@pytest.fixture
def saves(tmp_path):
    return SavesStore(root=tmp_path / "saves", keep=5, max_bytes=100_000)


@pytest.fixture
def people(tmp_path):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    held = {name: tokens.claim(tokens.mint_invite(name))[1] for name in ("alice-deck", "alice-pc", "bob-pc")}
    return tokens, held


@pytest.fixture
def tok(people):
    return people[1]


@pytest.fixture
def svc(played, saves, people):
    config = Config(token="client-token", admin_token=ADMIN, stream_token=STREAM)
    with serve(config, saves, played=played, token_store=people[0]) as server:
        yield server


def call(svc, method, path, token, body=None):
    raw = None if body is None else json.dumps(body).encode()
    status, _, out = send(f"{svc.url}{path}", method=method, body=raw, token=token)
    return status, json.loads(out) if out else None


def recent(svc, token):
    status, body = call(svc, "GET", "/played", token)
    assert status == 200 and body["version"] == 1
    return [(p["platform"], p["id"]) for p in body["played"]]


def test_plays_follow_the_user_across_devices_newest_first(svc, tok, clock):
    assert call(svc, "POST", "/played/n64/usa.super_mario_64", tok["alice-deck"])[0] == 200
    clock.now += 60
    call(svc, "POST", "/played/snes/usa.super_metroid", tok["alice-pc"])
    assert recent(svc, tok["alice-pc"]) == [("snes", "usa.super_metroid"), ("n64", "usa.super_mario_64")]
    clock.now += 60
    _, again = call(svc, "POST", "/played/n64/usa.super_mario_64", tok["alice-pc"])
    assert again["plays"] == 2 and again["last_played"] == clock.now
    assert recent(svc, tok["alice-deck"])[0] == ("n64", "usa.super_mario_64")
    assert recent(svc, tok["bob-pc"]) == []


@pytest.mark.parametrize("path", ["/played/n64/../x", "/played/N64/usa.x", "/played/n64/mario", "/played/n64"])
def test_only_a_game_id_is_a_play(svc, tok, path):
    assert call(svc, "POST", path, tok["alice-pc"])[0] in (400, 404)


def test_a_service_token_has_no_plays(svc):
    assert call(svc, "GET", "/played", ADMIN)[0] in (401, 403)
    assert call(svc, "POST", "/played/n64/usa.x", STREAM)[0] == 401


def test_without_a_store_it_says_so(saves, people):
    with serve(Config(token="client-token"), saves, token_store=people[0]) as server:
        assert call(server, "GET", "/played", people[1]["alice-pc"])[0] == 503


def test_asking_how_a_game_plays_is_not_a_play(svc, tok):
    # The game page asks to decide whether to offer Play; the player posts once the game starts.
    assert call(svc, "GET", "/play/plan/snes/usa.super_metroid", tok["alice-pc"])[0] == 200
    assert recent(svc, tok["alice-deck"]) == []
    play = (Path(__file__).parents[2] / "src/gotg/service/static/play/app.js").read_text()
    start = play.index("window.EJS_onGameStart")
    assert play.index('at("/played/"', start) < play.index("};", start)


def test_save_pushes_seed_the_history_once(svc, tok, saves, played, clock):
    saves.save("alice", "env-n64-usa_super_mario_64", b"\x28\xb5\x2f\xfd mario", "", "alice-pc")
    saves.save("alice", "env-n64", b"\x28\xb5\x2f\xfd shared", "", "alice-pc")
    clock.now = 2_000_000_000
    call(svc, "POST", "/played/snes/usa.super_metroid", tok["alice-pc"])
    assert recent(svc, tok["alice-deck"]) == [("snes", "usa.super_metroid"), ("n64", "usa.super_mario_64")]
    saves.save("alice", "env-gba-usa_metroid_fusion", b"\x28\xb5\x2f\xfd fusion", "", "alice-pc")
    assert ("gba", "usa.metroid_fusion") not in recent(svc, tok["alice-deck"])


def test_an_attr_is_its_game_or_nothing():
    assert game_of_attr("env-n64-usa_the_legend_of_zelda") == ("n64", "usa.the_legend_of_zelda")
    assert game_of_attr("env-xboxseries-world_grand_theft_auto_vi") == ("xboxseries", "world.grand_theft_auto_vi")
    assert game_of_attr("env-n64") is None
    assert game_of_attr("env-n64-mario") is None
    # A browser's battery saves seed /played too; before, browser-only games never did.
    assert game_of_attr("env-web-gba-usa_metroid_fusion") == ("gba", "usa.metroid_fusion")
    assert game_of_attr("env-web-gba-usa_pokemon_emerald-randomizer") == ("gba", "usa.pokemon_emerald")
    assert game_of_attr(save_attr("snes", "usa.super_metroid")) == ("snes", "usa.super_metroid")
    assert game_of_attr("env-web-gba") is None
    listing = [{"attr": "env-gba-usa_x", "head": {"written_at": "2026-01-01T00:00:00Z"}}, {"attr": "env-gba"}]
    assert from_saves(listing) == [("gba", "usa.x", 1767225600)]


def test_the_history_is_capped_at_the_newest(tmp_path, clock):
    store = PlayedStore(db=tmp_path / "p.db", clock=clock, keep=3)
    for n in range(5):
        clock.now += 1
        store.play("alice", "n64", f"usa.game{n}")
    assert [r["id"] for r in store.recent("alice")] == ["usa.game4", "usa.game3", "usa.game2"]


def stars(svc, token):
    status, body = call(svc, "GET", "/stars", token)
    assert status == 200 and body["version"] == 1
    return {(s["platform"], s["id"]): s["variant"] for s in body["stars"]}


def test_a_star_follows_the_user_and_a_new_one_replaces_it(svc, tok):
    assert call(svc, "PUT", "/stars/gamecube/usa.super_mario_sunshine", tok["alice-deck"], {"variant": "bse"})[0] == 200
    assert stars(svc, tok["alice-pc"]) == {("gamecube", "usa.super_mario_sunshine"): "bse"}
    call(svc, "PUT", "/stars/gamecube/usa.super_mario_sunshine", tok["alice-pc"], {"variant": ""})
    assert stars(svc, tok["alice-deck"]) == {("gamecube", "usa.super_mario_sunshine"): ""}
    assert stars(svc, tok["bob-pc"]) == {}


def test_an_unstar_drops_it_and_says_whether_there_was_one(svc, tok):
    call(svc, "PUT", "/stars/n64/usa.super_mario_64", tok["alice-pc"], {"variant": "60fps"})
    assert call(svc, "DELETE", "/stars/n64/usa.super_mario_64", tok["alice-deck"]) == (200, {"removed": True})
    assert call(svc, "DELETE", "/stars/n64/usa.super_mario_64", tok["alice-deck"]) == (200, {"removed": False})
    assert stars(svc, tok["alice-pc"]) == {}


@pytest.mark.parametrize(
    ("path", "body"),
    [
        ("/stars/n64/usa.x", {"variant": "../x"}),
        ("/stars/n64/usa.x", {"variant": "Bse"}),
        ("/stars/n64/usa.x", {"variant": None}),
        ("/stars/n64/usa.x", ["bse"]),
        ("/stars/N64/usa.x", {"variant": "bse"}),
        ("/stars/n64/mario", {"variant": "bse"}),
        ("/stars/n64", {"variant": "bse"}),
    ],
)
def test_only_a_game_and_a_variant_name_make_a_star(svc, tok, path, body):
    assert call(svc, "PUT", path, tok["alice-pc"], body)[0] in (400, 404)
    assert stars(svc, tok["alice-pc"]) == {}


def test_a_service_token_has_no_stars(svc):
    assert call(svc, "GET", "/stars", ADMIN)[0] in (401, 403)
    assert call(svc, "PUT", "/stars/n64/usa.x", STREAM, {"variant": ""})[0] == 401


def test_stars_are_capped_at_the_newest(tmp_path, clock):
    store = PlayedStore(db=tmp_path / "s.db", clock=clock, keep=2)
    for n in range(3):
        clock.now += 1
        store.star("alice", "n64", f"usa.game{n}", "")
    assert [s["id"] for s in store.stars("alice")] == ["usa.game1", "usa.game2"]
