"""The ports store: a pushed portable build, kept newest-only and per user, and
the list of what the flake can build that the web app shows beside it."""

from __future__ import annotations

import hashlib
import http.client
import io
import json
import re
import zipfile
from pathlib import Path

import pytest
from harness import send, serve

from gotg.ports import PortsStore, TooLarge, available, offered, plain_runs_and_default
from gotg.service.app import Config
from gotg.service.routes_ports import ports_target
from gotg.tokens import TokenStore

GAMES = Path(__file__).resolve().parents[2] / "src" / "client" / "env" / "games"


@pytest.fixture
def ports(tmp_path):
    return PortsStore(root=tmp_path / "ports", max_bytes=1_000_000, games_dir=GAMES)


@pytest.fixture
def service(ports):
    with serve(Config(token="client-token"), ports=ports) as server:
        yield server.url


def put(url, output, body, headers=None, token="client-token"):
    return send(f"{url}/ports/{output}", method="PUT", body=body, token=token, headers=headers)


def test_available_lists_the_port_its_emulator_and_the_variants():
    entries = {e["output"]: e for e in available(GAMES, "n64", "usa.legend_of_zelda_ocarina_of_time_rev2")}
    assert list(entries)[:2] == [
        "n64.usa.legend_of_zelda_ocarina_of_time_rev2",
        "n64.usa.legend_of_zelda_ocarina_of_time_rev2.emulate",
    ]
    assert {"2p", "3p", "4p", "rando"} <= {e["variant"] for e in entries.values()}
    assert entries["n64.usa.legend_of_zelda_ocarina_of_time_rev2"]["description"] == (
        "Ocarina of Time — Ship of Harkinian."
    )
    # The usage line a variant header ends with is not its description.
    two = entries["n64.usa.legend_of_zelda_ocarina_of_time_rev2.2p"]["description"]
    assert two == "Ocarina of Time for 2."


def test_available_has_nothing_for_an_emulator_only_game_and_a_bad_shape():
    assert available(GAMES, "genesis", "usa.sonic_the_hedgehog_3") == []
    assert available(GAMES, "n64", "../../etc") == []
    assert available(None, "n64", "usa.donkey_kong_64") == []


def test_a_title_abbreviation_is_not_the_end_of_the_sentence():
    melee = available(GAMES, "gamecube", "usa.super_smash_bros_melee_rev2")[0]["description"]
    assert melee.startswith("Super Smash Bros. Melee — melee-pc")


def test_targets():
    assert ports_target("") == ("list",)
    assert ports_target("n64/usa.donkey_kong_64") == ("game", "n64", "usa.donkey_kong_64")
    assert ports_target("n64.usa.donkey_kong_64") == ("build", "n64.usa.donkey_kong_64")
    assert ports_target("n64.usa.super_mario_64.pc-2p/file") == ("file", "n64.usa.super_mario_64.pc-2p")
    assert ports_target("n64.usa.donkey_kong_64/other") is None
    assert ports_target("..%2f..") is None


def test_push_then_download_then_replace(service, ports):
    body = b"#!/bin/sh\necho portable\n" + bytes(range(256)) * 100
    status, _, raw = put(service, "n64.usa.donkey_kong_64", body, {"X-Gotg-Device": "deck"})
    assert status == 200
    meta = json.loads(raw)
    assert meta["sha256"] == hashlib.sha256(body).hexdigest() and meta["size"] == len(body) and meta["device"] == "deck"

    status, headers, got = send(f"{service}/ports/n64.usa.donkey_kong_64/file")
    assert status == 200 and got == body
    assert headers["ETag"] == f'"{meta["sha256"]}"'
    assert "gotg-n64.usa.donkey_kong_64.run" in headers["Content-Disposition"]
    # Resumable, like a game's files.
    status, _, tail = send(f"{service}/ports/n64.usa.donkey_kong_64/file", headers={"Range": "bytes=10-"})
    assert status == 206 and tail == body[10:]

    status, _, raw = send(f"{service}/ports/n64/usa.donkey_kong_64")
    listed = {e["output"]: e for e in json.loads(raw)["available"]}
    assert listed["n64.usa.donkey_kong_64"]["build"]["sha256"] == meta["sha256"]
    assert listed["n64.usa.donkey_kong_64.emulate"]["build"] is None

    # The newest build is the only one kept.
    assert put(service, "n64.usa.donkey_kong_64", b"second")[0] == 200
    files = sorted(p.name for p in (ports.root / "legacy" / "n64.usa.donkey_kong_64").iterdir())
    assert files == [f"build-{hashlib.sha256(b'second').hexdigest()[:12]}.run", "current.json"]
    assert send(f"{service}/ports/n64.usa.donkey_kong_64/file")[2] == b"second"

    assert [p["output"] for p in json.loads(send(f"{service}/ports")[2])["ports"]] == ["n64.usa.donkey_kong_64"]
    assert send(f"{service}/ports/n64.usa.donkey_kong_64", method="DELETE")[0] == 200
    assert send(f"{service}/ports/n64.usa.donkey_kong_64/file")[0] == 404


def test_a_claimed_hash_that_does_not_match_keeps_nothing(service, ports):
    status, _, raw = put(service, "n64.usa.donkey_kong_64", b"bytes", {"X-Gotg-Sha256": "0" * 64})
    assert status == 400 and b"hashes to" in raw
    directory = ports.root / "legacy" / "n64.usa.donkey_kong_64"
    assert [p.name for p in directory.iterdir()] == []


def test_over_the_cap_is_refused_before_the_body_is_read(service):
    host, port = service.removeprefix("http://").split(":")
    conn = http.client.HTTPConnection(host, int(port), timeout=10)
    conn.putrequest("PUT", "/ports/n64.usa.donkey_kong_64")
    conn.putheader("Authorization", "Bearer client-token")
    conn.putheader("Content-Length", str(10_000_000))
    conn.endheaders()
    response = conn.getresponse()
    assert response.status == 413
    conn.close()


def test_a_body_cut_short_leaves_no_file(service, ports):
    host, port = service.removeprefix("http://").split(":")
    conn = http.client.HTTPConnection(host, int(port), timeout=10)
    conn.putrequest("PUT", "/ports/n64.usa.donkey_kong_64")
    conn.putheader("Authorization", "Bearer client-token")
    conn.putheader("Content-Length", "1000")
    conn.endheaders()
    conn.send(b"only this")
    conn.sock.shutdown(1)
    response = conn.getresponse()
    assert response.status == 400
    conn.close()
    assert ports.meta("legacy", "n64.usa.donkey_kong_64") is None
    assert list((ports.root / "legacy" / "n64.usa.donkey_kong_64").iterdir()) == []


def test_shapes_and_methods(service):
    assert send(f"{service}/ports/n64.usa.donkey_kong_64/other")[0] == 404
    assert put(service, "../etc", b"x")[0] == 400
    assert put(service, "not-an-output", b"x")[0] == 404
    assert send(f"{service}/ports/n64/usa.donkey_kong_64", method="DELETE")[0] == 405
    assert send(f"{service}/ports", token=None)[0] == 401
    assert send(f"{service}/ports/n64.usa.donkey_kong_64")[0] == 404


def test_one_users_build_is_not_anothers(tmp_path, ports):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    alice = tokens.claim(tokens.mint_invite("alice-deck"))[1]
    bob = tokens.claim(tokens.mint_invite("bob-pc"))[1]
    with serve(Config(token="client-token"), ports=ports, token_store=tokens) as server:
        assert put(server.url, "n64.usa.donkey_kong_64", b"alice's", token=alice)[0] == 200
        assert send(f"{server.url}/ports/n64.usa.donkey_kong_64/file", token=bob)[0] == 404
        assert send(f"{server.url}/ports/n64.usa.donkey_kong_64/file", token=alice)[2] == b"alice's"


def test_no_store_is_a_503(tmp_path):
    with serve(Config(token="client-token")) as server:
        assert send(f"{server.url}/ports")[0] == 503
        assert put(server.url, "n64.usa.donkey_kong_64", b"x")[0] == 503


def test_no_store_still_lists_a_games_variants_for_the_mods_row():
    # The live site keeps no ports store, and its Mods: row came from this answer.
    with serve(Config(token="client-token"), games_dir=GAMES) as server:
        status, _, body = send(f"{server.url}/ports/gba/jpn.mother_3")
        assert status == 200
        said = json.loads(body)
        assert [(e["variant"], e["build"]) for e in said["available"]] == [("english", None)]
        assert said["plain_runs"] is True and said["default_variant"] == "" and said["store"] is False
        assert send(f"{server.url}/ports/gba/jpn.mother_3", token=None)[0] == 401
        assert send(f"{server.url}/ports/gba.jpn_mother_3-english")[0] == 503


def test_gta_vi_says_its_plain_build_does_not_run_and_darner_is_the_default():
    # Plain GTA VI on env-xboxseries exits by itself after ~32 s (request 026525d20802cb03).
    assert plain_runs_and_default(GAMES, "xboxseries", "world.grand_theft_auto_vi") == (False, "darner")


def test_a_game_without_its_json_runs_plain_with_no_default():
    assert plain_runs_and_default(GAMES, "gba", "world.pokemon_emerald_version") == (True, "")
    assert plain_runs_and_default(None, "xboxseries", "world.grand_theft_auto_vi") == (True, "")
    assert plain_runs_and_default(GAMES, "n64", "../../etc") == (True, "")


@pytest.mark.parametrize(
    ("said", "want"),
    [
        ({"plain_runs": False, "default_variant": "nope"}, (False, "")),
        ({"plain_runs": False, "default_variant": "../x"}, (False, "")),
        ({"default_variant": "hd"}, (True, "hd")),
        (["not", "a", "dict"], (True, "")),
    ],
)
def test_a_default_must_name_a_variant_file(tmp_path, said, want):
    (tmp_path / "n64").mkdir()
    (tmp_path / "n64" / "usa.zelda.hd.nix").touch()
    (tmp_path / "n64" / "usa.zelda.json").write_text(json.dumps(said))
    assert plain_runs_and_default(tmp_path, "n64", "usa.zelda") == want


def test_a_hidden_variant_is_not_offered_nor_the_default(tmp_path):
    (tmp_path / "n64").mkdir()
    for name in ("usa.zelda.hd.nix", "usa.zelda.larp.nix"):
        (tmp_path / "n64" / name).touch()
    said = {"plain_runs": False, "default_variant": "larp", "hidden_variants": ["larp"]}
    (tmp_path / "n64" / "usa.zelda.json").write_text(json.dumps(said))
    assert [b["variant"] for b in offered(tmp_path, "n64", "usa.zelda")] == ["hd"]
    assert [b["variant"] for b in available(tmp_path, "n64", "usa.zelda")] == ["hd", "larp"]
    assert plain_runs_and_default(tmp_path, "n64", "usa.zelda") == (False, "")


def test_every_games_json_names_variants_that_exist():
    for path in GAMES.glob("*/*.json"):
        said = json.loads(path.read_text())
        keys = {"plain_runs", "default_variant", "default_variant_by_gpu", "hidden_variants", "variants_for_gpus"}
        keys |= {"names", "groups"}
        assert set(said) <= keys, path
        named = [said.get("default_variant")] if "default_variant" in said else []
        # By the card the client and the picker read (env/gpu.sh); /ports knows no card.
        assert set(said.get("default_variant_by_gpu", {})) <= {"nvidia", "amd", "intel", "unknown"}, path
        named += list(said.get("default_variant_by_gpu", {}).values())
        named += list(said.get("names", {})) + [v for members in said.get("groups", {}).values() for v in members]
        named += said.get("hidden_variants", [])
        for variant, cards in said.get("variants_for_gpus", {}).items():
            assert cards and set(cards) <= {"nvidia", "amd", "intel", "unknown"}, (path, variant)
            named.append(variant)
        for variant in named:
            assert (path.parent / f"{path.stem}.{variant}.nix").is_file(), (path, variant)
        # A name is typed as a variant is, and must not be another one already; its own name
        # keeps a native build from being shown as "native" (GTA VI's pengvin).
        for variant, name in said.get("names", {}).items():
            assert re.match(r"^[a-z0-9][a-z0-9_-]*$", name), (path, name)
            assert name == variant or not (path.parent / f"{path.stem}.{name}.nix").exists(), (path, name)


def test_the_game_route_carries_plain_runs_and_the_default(service):
    status, _, body = send(f"{service}/ports/xboxseries/world.grand_theft_auto_vi", token="client-token")
    assert status == 200
    answer = json.loads(body)
    assert (answer["plain_runs"], answer["default_variant"]) == (False, "darner")
    assert [e["variant"] for e in answer["available"]] == [
        "darner",
        "pengvin",
        "vodka-continued-series-s",
        "vodka-continued",
    ]
    # Vodka Continued is one drop-down, Series X and Series S, and never a default.
    labels = {e["variant"]: e["label"] for e in answer["available"]}
    assert labels["vodka-continued"] == "Vodka Continued · Series X"
    assert labels["vodka-continued-series-s"] == "Vodka Continued · Series S"
    # Hidden from the list, larp is still a build the flake has.
    assert "larp" in [e["variant"] for e in available(GAMES, "xboxseries", "world.grand_theft_auto_vi")]


def test_a_build_in_a_drop_down_carries_its_group_and_what_it_is_within_it():
    builds = {b["variant"]: b for b in available(GAMES, "gamecube", "usa.animal_crossing")}
    assert (builds["mp"]["name"], builds["mp"]["group"], builds["mp"]["member"]) == ("online", "online", "join a town")
    assert builds["mp-2p"]["name"] == "online-2p"
    assert (builds["mp-2p"]["group"], builds["mp-2p"]["member"]) == ("online splitscreen", "2 screens")
    sm64 = {b["variant"]: b for b in available(GAMES, "n64", "usa.super_mario_64")}
    assert (sm64["pc"]["name"], sm64["pc"]["label"]) == ("native", "native") and "group" not in sm64["pc"]


def bundle(output="n64.usa.donkey_kong_64", body=b"launcher", windows=None) -> bytes:
    """A game's exe as nix/windows/bundle.nix makes one: gotg.exe, then its spec (home.rs)."""
    spec = json.dumps({"output": output, "windows": {"version": 2} if windows is None else windows}).encode()
    return b"MZ" + body + spec + len(spec).to_bytes(8, "little") + b"GOTGSPEC"


def tool(names=("ares.exe",)) -> tuple[str, bytes]:
    buffer = io.BytesIO()
    with zipfile.ZipFile(buffer, "w") as z:
        for name in names:
            # A fixed date: the bytes, and so the test ids xdist compares, stay put.
            z.writestr(zipfile.ZipInfo(name, (1980, 1, 1, 0, 0, 0)), f"contents of {name}")
    body = buffer.getvalue()
    return f"ares-v146-{hashlib.sha256(body).hexdigest()[:8]}", body


def test_win_targets():
    assert ports_target("n64.usa.donkey_kong_64/win") == ("build", "n64.usa.donkey_kong_64", "win")
    assert ports_target("n64.usa.donkey_kong_64/win/file") == ("file", "n64.usa.donkey_kong_64", "win")
    assert ports_target("n64.usa.donkey_kong_64/win/other") is None
    assert ports_target("n64.usa.donkey_kong_64/win/file/x") is None
    assert ports_target("tools/ares-v146-0123abcd") == ("tool", "ares-v146-0123abcd")
    assert ports_target("tools/ares-v146-0123abcd/file") == ("toolfile", "ares-v146-0123abcd")
    assert ports_target("tools/ares-v146") is None
    assert ports_target("tools/ares-v146-0123abcd/x") is None


def test_a_tool_is_pushed_once_and_shared(service, ports):
    name, body = tool()
    assert send(f"{service}/ports/tools/{name}", method="HEAD")[0] == 404
    status, _, raw = send(f"{service}/ports/tools/{name}", method="PUT", body=body)
    assert status == 200 and json.loads(raw)["sha256"] == hashlib.sha256(body).hexdigest()
    assert send(f"{service}/ports/tools/{name}", method="HEAD")[0] == 200
    status, headers, got = send(f"{service}/ports/tools/{name}/file")
    assert status == 200 and got == body and headers["ETag"] == f'"{hashlib.sha256(body).hexdigest()}"'
    assert send(f"{service}/ports/tools/{name}/file", headers={"Range": "bytes=2-"})[2] == body[2:]
    # The store is no game's: the listing has none of it.
    assert json.loads(send(f"{service}/ports")[2])["ports"] == []
    assert send(f"{service}/ports/tools/{name}/file", method="PUT", body=body)[0] == 405


@pytest.mark.parametrize(
    ("body", "why"),
    [
        (tool()[1] + b"x", b"not the tool"),
        (b"MZ not a zip", b"not the tool"),
    ],
)
def test_a_tool_whose_bytes_are_not_its_name_keeps_nothing(service, ports, body, why):
    name = tool()[0]
    status, _, raw = send(f"{service}/ports/tools/{name}", method="PUT", body=body)
    assert status == 400 and why in raw, raw
    assert ports.tool_meta("legacy", name) is None


def test_a_tool_must_be_a_zip_inside_itself(service, ports):
    for names, why in ((("../evil.dll",), b"outside"), (("C:/x",), b"outside")):
        name, body = tool(names)
        status, _, raw = send(f"{service}/ports/tools/{name}", method="PUT", body=body)
        assert status == 400 and why in raw, raw
    body = b"not a zip"
    name = f"x-1-{hashlib.sha256(body).hexdigest()[:8]}"
    status, _, raw = send(f"{service}/ports/tools/{name}", method="PUT", body=body)
    assert status == 400 and b"does not start like one" in raw


def test_a_windows_exe_sits_beside_the_run_and_is_its_own(service, ports):
    output = "n64.usa.donkey_kong_64"
    run = b"#!/bin/sh\necho portable\n"
    win = bundle()
    assert put(service, output, run)[0] == 200
    status, _, raw = send(f"{service}/ports/{output}/win", method="PUT", body=win, headers={"X-Gotg-Device": "deck"})
    assert status == 200
    meta = json.loads(raw)
    assert meta["kind"] == "win" and meta["sha256"] == hashlib.sha256(win).hexdigest() and meta["size"] == len(win)

    directory = ports.root / "legacy" / output
    digest = meta["sha256"][:12]
    assert sorted(p.name for p in directory.iterdir()) == sorted(
        ["current.json", f"build-{hashlib.sha256(run).hexdigest()[:12]}.run", "win.json", f"win-{digest}.exe"]
    )

    status, headers, got = send(f"{service}/ports/{output}/win/file")
    assert status == 200 and got == win
    assert f"gotg-{output}.exe" in headers["Content-Disposition"]
    assert headers["ETag"] == f'"{meta["sha256"]}"'
    assert send(f"{service}/ports/{output}/win/file", headers={"Range": "bytes=4-"})[2] == win[4:]
    assert send(f"{service}/ports/{output}/file")[2] == run
    assert json.loads(send(f"{service}/ports/{output}/win")[2])["file"] == f"win-{digest}.exe"
    assert json.loads(send(f"{service}/ports/{output}")[2])["kind"] == "run"

    listed = json.loads(send(f"{service}/ports")[2])["ports"]
    assert [(p["output"], p["kind"]) for p in listed] == [(output, "run"), (output, "win")]

    # Newest only, per kind: a second exe replaces the first and leaves the .run.
    second = bundle(body=b"newer launcher")
    assert send(f"{service}/ports/{output}/win", method="PUT", body=second)[0] == 200
    exes = [p.name for p in directory.iterdir() if p.suffix == ".exe"]
    assert exes == [f"win-{hashlib.sha256(second).hexdigest()[:12]}.exe"]

    # Dropping one kind leaves the other.
    assert send(f"{service}/ports/{output}/win", method="DELETE")[0] == 200
    assert send(f"{service}/ports/{output}/win/file")[0] == 404
    assert send(f"{service}/ports/{output}/file")[2] == run
    assert send(f"{service}/ports/{output}/win", method="DELETE")[0] == 404


def test_the_games_page_has_its_windows_exes_even_for_an_emulator_only_game(service):
    assert send(f"{service}/ports/genesis/usa.sonic_the_hedgehog_3")[0] == 200
    empty = json.loads(send(f"{service}/ports/genesis/usa.sonic_the_hedgehog_3")[2])
    assert empty == {
        "version": 1,
        "available": [],
        "windows": [],
        "runtimes": {},
        "plain_runs": True,
        "default_variant": "",
    }

    sonic = "genesis.usa.sonic_the_hedgehog_3"
    assert send(f"{service}/ports/{sonic}/win", method="PUT", body=bundle(sonic))[0] == 200
    two = f"{sonic}.2p"
    assert send(f"{service}/ports/{two}/win", method="PUT", body=bundle(two))[0] == 200
    # Another game whose id starts the same is not this one's.
    other = "genesis.usa.sonic_the_hedgehog_3_and_knuckles"
    assert send(f"{service}/ports/{other}/win", method="PUT", body=bundle(other))[0] == 200

    windows = json.loads(send(f"{service}/ports/genesis/usa.sonic_the_hedgehog_3")[2])["windows"]
    assert [(w["output"], w["variant"]) for w in windows] == [(sonic, ""), (two, "2p")]
    assert windows[0]["build"]["kind"] == "win" and windows[0]["build"]["size"] > 0

    # A .run of the game is not a Windows build.
    assert put(service, "n64.usa.donkey_kong_64", b"run")[0] == 200
    available = json.loads(send(f"{service}/ports/n64/usa.donkey_kong_64")[2])
    assert available["windows"] == []


@pytest.mark.parametrize(
    ("body", "why"),
    [
        (b"#!/bin/sh\necho not an exe\n", b"no game spec"),
        (b"MZ" + b"\0" * 64, b"no game spec"),
        (b"MZ" + (1 << 40).to_bytes(8, "little") + b"GOTGSPEC", b"out of range"),
        (b"MZ{" + (1).to_bytes(8, "little") + b"GOTGSPEC", b"not JSON"),
        (bundle("n64.usa.banjo_kazooie"), b"not n64.usa.donkey_kong_64"),
        (bundle(windows={"version": 1}), b"no version 2"),
    ],
)
def test_a_windows_upload_that_is_not_a_bundle_keeps_nothing(service, ports, body, why):
    status, _, raw = send(f"{service}/ports/n64.usa.donkey_kong_64/win", method="PUT", body=body)
    assert status == 400 and why in raw, raw
    assert ports.meta("legacy", "n64.usa.donkey_kong_64", "win") is None
    assert list((ports.root / "legacy" / "n64.usa.donkey_kong_64").iterdir()) == []


def test_a_windows_exe_has_its_own_cap(tmp_path):
    store = PortsStore(root=tmp_path / "ports", max_bytes=1_000_000, max_win_bytes=20)
    body = bundle()
    with pytest.raises(TooLarge, match="Windows"):
        store.put("legacy", "n64.usa.donkey_kong_64", io.BytesIO(body).read, len(body), kind="win")
    assert store.put("legacy", "n64.usa.donkey_kong_64", io.BytesIO(body).read, len(body))["kind"] == "run"
    with pytest.raises(ValueError, match="kind"):
        store.meta("legacy", "n64.usa.donkey_kong_64", "exe")


def test_win_shapes_and_methods(service):
    assert send(f"{service}/ports/n64.usa.donkey_kong_64/win/file", method="PUT", body=b"x")[0] == 405
    assert send(f"{service}/ports/n64.usa.donkey_kong_64/win", token=None)[0] == 401
    assert send(f"{service}/ports/n64.usa.donkey_kong_64/win")[0] == 404
