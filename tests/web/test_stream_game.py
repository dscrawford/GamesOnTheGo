"""Streaming one game from the website: the machine chooser, the play page's request, and the mock's v2."""

from __future__ import annotations

import json
import shutil
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parent.parent.parent
sys.path[:0] = [str(ROOT / "tests" / "service"), str(Path(__file__).parent)]
from harness import send, serve  # noqa: E402
from mock_server import MACHINES, REACH  # noqa: E402
from mock_server import serve as mock  # noqa: E402

from gotg.service.app import Config  # noqa: E402

STATIC = ROOT / "src" / "gotg" / "service" / "static"
GAME = "n64/usa.game_00"
node = pytest.mark.skipif(shutil.which("node") is None, reason="node is not on PATH")


@pytest.fixture
def mocked():
    server = mock()
    try:
        yield f"http://127.0.0.1:{server.server_port}"
    finally:
        server.shutdown()


def as_admin(base, path, method="GET", body=None):
    headers = {"Cookie": "gotg_session=admin", "Content-Type": "application/json"}
    status, _, said = send(f"{base}{path}", method, None, json.dumps(body).encode() if body else None, headers)
    return status, json.loads(said)


def js(module: Path, expression: str, prelude: str = ""):
    script = f"import * as m from {json.dumps(str(module))}; {prelude} console.log(JSON.stringify({expression}));"
    run = subprocess.run(["node", "--input-type=module", "-e", script], capture_output=True, text=True, check=True)
    return json.loads(run.stdout)


def chooser(hosts, reaches, machines, game=GAME, variant=""):
    prelude = f"const reaches = new Map(Object.entries({json.dumps(reaches)}));"
    expression = (
        f"m.choices({json.dumps(hosts)}, reaches, {json.dumps(machines)}, {json.dumps(game)},"
        f" {{variant: {json.dumps(variant)}}})"
    )
    return js(STATIC / "js" / "stream.js", expression, prelude)


# --- the chooser -------------------------------------------------------------------


@node
def test_every_machine_is_listed_with_what_it_can_do_and_why_not(mocked):
    hosts = as_admin(mocked, f"/stream/hosts?game={GAME}")[1]["hosts"]
    rows = {r["name"]: r for r in chooser(hosts, REACH, MACHINES)}
    # The cluster's shared host is not playable in a browser; only the person's own are listed.
    # Ready first, then the machine that builds it first, then the rest by name.
    assert list(rows) == ["desk", "cluster", "attic", "den", "htpc", "laptop"]
    assert {n: (r["state"], r["can"]) for n, r in rows.items()} == {
        "attic": ("unreachable", False),
        "cluster": ("install", True),
        "den": ("locked", False),
        "desk": ("ready", True),
        "htpc": ("older", False),
        "laptop": ("busy", False),
    }
    assert rows["htpc"]["picker"] and "streams its GOTG picker only today" in rows["htpc"]["reason"]
    assert rows["laptop"]["reason"] == "laptop is busy: streaming snes/jpn.mario"
    assert rows["den"]["reason"] == "den is locked"
    assert rows["attic"]["reason"].startswith("not offering browser play: the bridge on attic")


@node
def test_a_game_the_machine_lacks_says_installs_first_and_is_offered_as_an_install(mocked):
    hosts = as_admin(mocked, "/stream/hosts?game=n64/usa.game_02")[1]["hosts"]
    desk = next(r for r in chooser(hosts, REACH, MACHINES, "n64/usa.game_02") if r["name"] == "desk")
    assert (desk["state"], desk["label"], desk["can"]) == ("install", "installs first", True)
    assert (desk["install"], desk["builds"]) == (True, False)
    assert desk["reason"] == "not installed on desk yet: choose it to install, then stream"


@node
def test_a_machine_whose_first_play_builds_the_game_is_offered_and_says_so(mocked):
    # The cluster pod, as the real registry has it: installed nothing, and gotg play builds unattended.
    hosts = as_admin(mocked, f"/stream/hosts?game={GAME}")[1]["hosts"]
    cluster = next(x for x in hosts if x["name"] == "cluster")
    assert cluster["game"]["installed"] is False and cluster["builds_on_play"] is True
    row = next(r for r in chooser(hosts, REACH, MACHINES) if r["name"] == "cluster")
    assert (row["state"], row["label"], row["can"], row["builds"]) == ("install", "installs first", True, True)
    assert row["reason"] == "builds it first, about a minute" and row["install"] is False


@node
def test_a_host_that_never_says_builds_on_play_is_asked_to_install_not_to_build():
    host = {"name": "desk", "owner": "admin", "shared": False, "expires_at": 4e9, "protocol": 1, "busy": ""}
    host["game"] = {"installed": False, "runnable": True}
    [row] = chooser([host], {"desk": {"reachable": True, "game": True}}, [])
    assert (row["state"], row["can"], row["install"], row["builds"]) == ("install", True, True, False)


@node
def test_a_busy_machine_that_would_build_it_is_still_busy():
    host = {"name": "cluster", "owner": "admin", "shared": False, "expires_at": 4e9, "protocol": 1}
    host |= {
        "busy": "streaming n64/usa.game_01",
        "builds_on_play": True,
        "game": {"installed": False, "runnable": True},
    }
    [row] = chooser([host], {"cluster": {"reachable": True, "game": True}}, [])
    assert (row["state"], row["can"]) == ("busy", False)


@node
def test_a_platform_the_machine_does_not_run_is_said(mocked):
    hosts = as_admin(mocked, "/stream/hosts?game=switch/usa.zelda")[1]["hosts"]
    desk = next(r for r in chooser(hosts, REACH, MACHINES, "switch/usa.zelda") if r["name"] == "desk")
    assert (desk["state"], desk["reason"]) == ("cannot", "desk does not run switch")


@node
def test_a_bridge_that_would_start_the_picker_is_older_gotg_and_offers_the_picker():
    host = {"name": "desk", "owner": "admin", "shared": False, "expires_at": 4e9, "protocol": 1, "busy": ""}
    host["game"] = {"installed": True, "runnable": True}
    [row] = chooser([host], {"desk": {"reachable": True, "game": False}}, [])
    assert (row["state"], row["label"], row["can"], row["picker"]) == ("older", "older GOTG", False, True)


@node
def test_an_older_gotg_that_can_stream_the_game_still_may():
    host = {"name": "desk", "owner": "admin", "shared": False, "expires_at": 4e9, "protocol": 1, "busy": ""}
    host["game"] = {"installed": True, "runnable": True}
    machines = [{"name": "desk", "owner": "admin", "current": False}]
    [row] = chooser([host], {"desk": {"reachable": True, "game": True}}, machines)
    assert (row["state"], row["label"], row["can"]) == ("ready", "ready · older GOTG", True)


@node
def test_a_machine_still_being_asked_says_so_and_a_failed_ask_is_its_reason():
    host = {"name": "desk", "owner": "admin", "shared": False, "expires_at": 4e9}
    [row] = chooser([host], {}, [])
    assert (row["state"], row["can"]) == ("asking", False)
    prelude = "const reaches = new Map([['desk', new Error('the service answered 503')]]);"
    [row] = js(
        STATIC / "js" / "stream.js", f"m.choices([{json.dumps(host)}], reaches, [], {json.dumps(GAME)})", prelude
    )
    assert row["reason"] == "not offering browser play: the service answered 503"


@node
def test_a_mod_only_machine_is_ready_for_that_mod_and_installs_first_for_the_plain_game():
    # GTA VI on the desktop: larp and vodka built, the plain game never.
    host = {"name": "desktop", "owner": "admin", "shared": False, "expires_at": 4e9, "protocol": 1, "busy": ""}
    host["game"] = {"installed": False, "runnable": True, "variant": "", "installed_variants": ["larp", "vodka"]}
    reach = {"desktop": {"reachable": True, "game": True}}
    [plain] = chooser([host], reach, [])
    assert (plain["state"], plain["label"], plain["install"]) == ("install", "installs first", True)
    assert (
        plain["reason"] == "not installed on desktop yet: choose it to install, then stream (built there: larp, vodka)"
    )
    [vodka] = chooser([host], reach, [], variant="vodka")
    assert (vodka["state"], vodka["label"], vodka["can"]) == ("ready", "ready", True)
    [hd] = chooser([host], reach, [], variant="hd")
    assert hd["install"]
    assert (
        hd["reason"]
        == "hd is not installed on desktop yet: choose it to install, then stream (built there: larp, vodka)"
    )


@node
def test_a_registry_without_installed_variants_knows_only_the_plain_build():
    host = {"name": "desk", "owner": "admin", "shared": False, "expires_at": 4e9, "protocol": 1, "busy": ""}
    host["game"] = {"installed": True, "runnable": True}
    reach = {"desk": {"reachable": True, "game": True}}
    assert chooser([host], reach, [])[0]["state"] == "ready"
    assert chooser([host], reach, [], variant="vodka")[0]["state"] == "install"


@node
def test_the_mods_offered_are_the_plain_game_then_the_ports_variants(mocked):
    ports = as_admin(mocked, f"/ports/{GAME}")[1]["available"]
    assert js(STATIC / "js" / "stream.js", f"m.builds({json.dumps(ports)})") == ["", "emulate"]
    assert js(STATIC / "js" / "stream.js", "m.builds(null)") == [""]
    hosts = as_admin(mocked, f"/stream/hosts?game={GAME}&variant=emulate")[1]["hosts"]
    desk = next(r for r in chooser(hosts, REACH, MACHINES, variant="emulate") if r["name"] == "desk")
    assert desk["state"] == "ready"


def first_build(offered, **kw):
    return js(STATIC / "js" / "stream.js", f"m.firstBuild({json.dumps(offered)}, {json.dumps(kw)})")


@node
def test_a_game_whose_plain_build_does_not_run_offers_its_mods_and_starts_on_the_default(mocked):
    said = as_admin(mocked, "/ports/xboxseries/world.grand_theft_auto_vi")[1]
    offered = js(
        STATIC / "js" / "stream.js", f"m.builds({json.dumps(said['available'])}, {json.dumps(said['plain_runs'])})"
    )
    assert offered == ["darner", "larp", "vodka"]
    assert first_build(offered, plainRuns=False, defaultVariant=said["default_variant"]) == "vodka"


@node
def test_without_a_default_a_game_whose_plain_build_does_not_run_starts_on_its_first_mod():
    assert first_build(["larp", "vodka"], plainRuns=False) == "larp"


@node
def test_a_game_whose_plain_build_runs_starts_on_it_unless_a_default_is_declared():
    assert first_build(["", "hd"]) == ""
    assert first_build(["", "hd"], defaultVariant="hd") == "hd"
    assert first_build(["", "hd"], defaultVariant="gone") == ""
    assert js(STATIC / "js" / "stream.js", "m.builds([], false)") == [""]


def test_the_game_menu_starts_on_that_build():
    detail = (STATIC / "js" / "views" / "detail.js").read_text()
    start = 'pick.variant = firstBuild(offered, { plainRuns, defaultVariant: said?.default_variant || "", star });'
    assert start in detail
    assert "preferred" not in detail


def test_the_chooser_links_to_the_play_page_for_that_build():
    api = (STATIC / "js" / "api.js").read_text()
    assert 'export const streamGameUrl = (name, game, builds = false, variant = "") =>' in api
    assert "...(variant ? { variant } : {})" in api
    detail = (STATIC / "js" / "views" / "detail.js").read_text()
    assert "api.streamGameUrl(row.name, key, row.builds, variant)" in detail


def test_the_game_page_has_one_stream_action_not_a_row_per_host():
    detail = (STATIC / "js" / "views" / "detail.js").read_text()
    assert detail.count('"⇶ Stream"') == 1 and "Stream from" not in detail


# --- the play page with ?game= ------------------------------------------------------


@node
@pytest.mark.parametrize(
    ("search", "want"),
    [
        ("?game=n64/usa.game_00", {"game": GAME, "variant": "", "builds": False}),
        ("?game=n64/usa.game_00&variant=hd", {"game": GAME, "variant": "hd", "builds": False}),
        ("?game=n64/usa.game_00&builds=1", {"game": GAME, "variant": "", "builds": True}),
        ("", None),
        ("?game=../admin", None),
        ("?game=n64", None),
    ],
)
def test_the_play_page_takes_a_game_or_plays_the_picker(search, want):
    assert js(STATIC / "stream" / "game.js", f"m.wanted({json.dumps(search)})") == want


@node
def test_the_offer_asks_the_bridge_for_gotg_game_once():
    sdp = "v=0\r\ns=-\r\na=x-gotg-app:picker\r\nm=video 9 UDP 96\r\n"
    assert js(STATIC / "stream" / "game.js", f"m.asGame({json.dumps(sdp)})") == (
        "v=0\r\ns=-\r\na=x-gotg-app:game\r\nm=video 9 UDP 96\r\n"
    )


@node
@pytest.mark.parametrize(
    ("record", "said"),
    [
        ({"state": "pending"}, "Asking desk to start the game…"),
        ({"state": "claimed", "reason": "building"}, "desk is starting the game: building"),
        ({"state": "refused", "reason": "busy"}, "desk refused: busy"),
        ({"state": "ended"}, "The game ended"),
    ],
)
def test_the_requests_state_is_said(record, said):
    assert js(STATIC / "stream" / "game.js", f"m.requestText('desk', {json.dumps(record)})") == said


@node
def test_a_first_play_says_it_builds_until_the_host_says_more():
    said = js(STATIC / "stream" / "game.js", "m.requestText('cluster', {state: 'claimed'}, true)")
    assert said == "cluster is building the game first; about a minute"
    said = js(
        STATIC / "stream" / "game.js", "m.requestText('cluster', {state: 'claimed', reason: 'building 40%'}, true)"
    )
    assert said == "cluster is starting the game: building 40%"


@node
@pytest.mark.parametrize(
    ("state", "covered"), [("pending", True), ("claimed", True), ("playing", False), ("ended", False)]
)
def test_the_video_is_covered_until_the_host_says_playing(state, covered):
    assert js(STATIC / "stream" / "game.js", f"m.waiting({{state: {json.dumps(state)}}})") is covered


# --- the mock keeps to card 2's wire --------------------------------------------------


def test_the_mock_answers_v1_without_v2_fields_and_v2_with_them(mocked):
    v1 = as_admin(mocked, "/stream/hosts")[1]
    assert v1["version"] == 1 and "protocol" not in v1["hosts"][0]
    v2 = as_admin(mocked, f"/stream/hosts?game={GAME}")[1]
    assert v2["version"] == 2
    desk = next(x for x in v2["hosts"] if x["name"] == "desk")
    assert desk["game"]["installed"] is True and desk["game"]["installed_variants"] == ["", "emulate"]
    assert desk["protocol"] == 1


def test_the_mocks_v2_record_has_the_registrys_shape(mocked, tmp_path):
    hosts = pytest.importorskip("gotg.hosts")
    store = hosts.HostStore(db=tmp_path / "hosts.db")
    stub = as_admin(mocked, f"/stream/hosts?game={GAME}")[1]
    node2 = stub["hosts"][-1]
    fields = {k: v for k, v in node2.items() if k in (*hosts.FIELDS, *hosts.V2_FIELDS)}
    store.beat(hosts.SHARED_OWNER, hosts.parse_host(fields))
    with serve(Config(token="legacy-token", stream_token="stream-token"), hosts=store) as svc:
        real = json.loads(svc.call("GET", f"/stream/hosts?game={GAME}", token="stream-token")[2])
    assert real.keys() == stub.keys() and real["version"] == stub["version"]
    assert {k: type(v) for k, v in real["hosts"][0].items()} == {k: type(v) for k, v in node2.items()}


def test_a_request_is_posted_read_and_let_go(mocked):
    status, made = as_admin(mocked, "/stream/requests", "POST", {"host": "desk", "game": GAME, "client": "browser"})
    assert status == 200 and made["state"] == "pending" and made["app"] == "GOTG game"
    assert as_admin(mocked, f"/stream/requests/{made['id']}")[1]["state"] == "pending"
    status, ended = as_admin(mocked, f"/stream/requests/{made['id']}", "POST", {"state": "ended", "reason": "x"})
    assert status == 200 and ended["state"] == "ended"
    status, said = as_admin(mocked, "/stream/requests", "POST", {"host": "htpc", "game": GAME, "client": "browser"})
    assert (status, said["error"]) == (409, "htpc takes no per-game requests")


def test_the_mock_serves_the_play_page(mocked):
    status, _, body = send(f"{mocked}/stream/play/desk?game={GAME}", token=None)
    assert status == 200 and b"-/app.js" in body
    status, _, body = send(f"{mocked}/stream/play/-/game.js", token=None)
    assert status == 200 and b"export function wanted" in body


@node
@pytest.mark.parametrize(
    ("packets", "waited", "retried", "verdict"),
    [
        (120, 2000, False, "ok"),
        (0, 3000, False, "wait"),
        (0, 8000, False, "retry"),
        (0, 8000, True, "give up"),
        (5, 9000, True, "ok"),
    ],
)
def test_a_stream_with_no_picture_is_started_once_more_then_said(packets, waited, retried, verdict):
    # node3: a launch now and then sent no video, under a page that said "Playing".
    assert js(STATIC / "stream" / "game.js", f"m.pictureCheck({packets}, {waited}, {str(retried).lower()})") == verdict


@node
def test_the_mods_choice_says_native_and_emulate_and_folds_split_screens():
    from gotg.ports import available

    ports = available(ROOT / "src" / "client" / "env" / "games", "n64", "usa.super_mario_64")
    stream = STATIC / "js" / "stream.js"
    offered = js(stream, f"m.builds({json.dumps(ports)})")
    rows = js(stream, f"m.modsChoices({json.dumps(offered)}, {json.dumps(ports)})")
    assert [r["label"] for r in rows] == ["emulate", "native", "native splitscreen"]
    assert rows[2]["value"] == "group:native splitscreen"
    assert [s["label"] for s in rows[2]["members"]] == ["2 screens", "3 screens", "4 screens"]
    assert [s["variant"] for s in rows[2]["members"]] == ["pc-2p", "pc-3p", "pc-4p"]


@node
@pytest.mark.parametrize(
    ("platform", "game", "want"),
    [
        ("gamecube", "usa.animal_crossing", [("online", ["join a town", "host your town"])]),
        ("n64", "usa.mario_party_3", [("combo", ["MP3 + MP2 + MP1", "MP3 + MP2"])]),
        ("switch", "world.legend_of_zelda_breath_of_the_wild", [("frame rate", ["60 fps", "120 fps"])]),
    ],
)
def test_the_mods_choice_has_the_picker_s_drop_downs(platform, game, want):
    from gotg.ports import available

    ports = available(ROOT / "src" / "client" / "env" / "games", platform, game)
    stream = STATIC / "js" / "stream.js"
    offered = js(stream, f"m.builds({json.dumps(ports)})")
    rows = js(stream, f"m.modsChoices({json.dumps(offered)}, {json.dumps(ports)})")
    got = [(r["label"], [m["label"] for m in r["members"]]) for r in rows if "members" in r]
    assert got[: len(want)] == want


@node
def test_a_lone_split_screen_is_a_choice_of_its_own():
    ports = [{"variant": "2p", "label": "splitscreen · 2 screens", "group": "splitscreen", "member": "2 screens"}]
    rows = js(STATIC / "js" / "stream.js", f'm.modsChoices(["", "2p", "rando"], {json.dumps(ports)})')
    assert rows == [
        {"value": "", "label": "emulate"},
        {"value": "2p", "label": "splitscreen · 2 screens"},
        {"value": "rando", "label": "rando"},
    ]


@node
def test_emulate_is_offered_only_as_the_way_back_from_a_native_port():
    stream = STATIC / "js" / "stream.js"
    native = [{"variant": "", "label": "native"}, {"variant": "emulate", "label": "emulate"}]
    tuned = [{"variant": "", "label": "emulate"}, {"variant": "emulate", "label": "emulate"}, {"variant": "60fps"}]
    assert js(stream, f"m.builds({json.dumps(native)})") == ["", "emulate"]
    assert js(stream, f"m.builds({json.dumps(tuned)})") == ["", "60fps"]


@node
def test_the_star_comes_before_the_default_but_never_a_plain_build_that_does_not_run():
    assert first_build(["", "hd"], defaultVariant="hd", star="") == ""
    assert first_build(["", "hd", "dx"], defaultVariant="hd", star="dx") == "dx"
    assert first_build(["larp", "vodka"], plainRuns=False, defaultVariant="vodka", star="") == "vodka"
    assert first_build(["", "hd"], star="gone") == ""


@node
def test_the_starred_build_and_its_drop_down_carry_the_star():
    rows = [
        {"value": "", "label": "emulate"},
        {"value": "group:splitscreen", "label": "splitscreen", "members": [{"variant": "2p", "label": "2 screens"}]},
    ]
    marked = js(STATIC / "js" / "stream.js", f"m.markStar({json.dumps(rows)}, '2p')")
    assert [r["label"] for r in marked] == ["emulate", "splitscreen ★"]
    assert marked[1]["members"][0]["label"] == "2 screens ★"
    plain = js(STATIC / "js" / "stream.js", f"m.markStar({json.dumps(rows)}, '')")
    assert plain[0]["label"] == "emulate ★"
    assert js(STATIC / "js" / "stream.js", f"m.markStar({json.dumps(rows)}, null)") == rows


def test_dont_ask_again_is_the_star_on_the_service():
    detail = (STATIC / "js" / "views" / "detail.js").read_text()
    assert "Don't ask again" in detail and "api.setStar(platform, id, next)" in detail
    api = (STATIC / "js" / "api.js").read_text()
    assert 'call(at, { method: "DELETE" })' in api and 'call("/stars")' in api
