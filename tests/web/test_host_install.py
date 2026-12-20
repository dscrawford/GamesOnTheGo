"""Installing a game on one of the person's machines from the website: install.js and the mock's #118 requests."""

from __future__ import annotations

import json
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).parent))
from mock_server import serve as mock  # noqa: E402
from test_stream_game import GAME, STATIC, as_admin, js, node  # noqa: E402

INSTALL = STATIC / "js" / "install.js"
# Far from 0, as a real clock is (gotg-snags: a quiet clock that starts at 0 is late at once).
NOW = 1_766_000_000_000
LACKS = "n64/usa.game_02"


@pytest.fixture
def mocked():
    server = mock()
    try:
        yield f"http://127.0.0.1:{server.server_port}"
    finally:
        server.shutdown()


def run(steps: str, now: int = NOW):
    """Applies `steps` (JS on `s`) to a fresh install of USA Game 02 on desk, and returns state, words and tone."""
    prelude = f"let s = m.begun('desk', {json.dumps(LACKS)}, 'USA Game 02', {NOW}); {steps};"
    return js(INSTALL, f"{{...s, words: m.words(s, {now}), tone: m.tone(s, {now}), going: m.going(s, {now})}}", prelude)


@node
def test_an_install_just_asked_for_says_asking():
    said = run("")
    assert (said["state"], said["tone"], said["going"]) == ("asking", "asking", True)
    assert said["words"] == "desk: asking to install USA Game 02"
    assert said["variant"] == ""


@node
def test_a_posted_install_waits_for_the_host_with_the_same_words():
    said = run(f"s = m.posted(s, {{id: 'ab12cd34ef56ab78', state: 'pending', reason: ''}}, {NOW + 50})")
    assert (said["id"], said["state"], said["heardAt"]) == ("ab12cd34ef56ab78", "pending", NOW + 50)
    assert said["words"] == "desk: asking to install USA Game 02"


@node
@pytest.mark.parametrize(
    ("reason", "words"),
    [
        ("desk is starting the install", "desk: installing USA Game 02 · desk is starting the install"),
        ("downloading 45% · 1.2 GB of 2.6 GB", "desk: installing USA Game 02 · downloading 45% · 1.2 GB of 2.6 GB"),
        ("building the emulator · 3 of 12", "desk: installing USA Game 02 · building the emulator · 3 of 12"),
        ("", "desk: installing USA Game 02"),
    ],
)
def test_the_hosts_progress_is_the_chips_words(reason, words):
    record = {"state": "claimed", "reason": reason}
    said = run(f"s = m.posted(s, {{id: 'x'.repeat(16)}}, {NOW}); s = m.heard(s, {json.dumps(record)}, {NOW + 1})")
    assert (said["state"], said["tone"], said["words"]) == ("claimed", "installing", words)


@node
def test_an_ended_install_says_ready_and_stops():
    record = {"state": "ended", "reason": "installed on desk"}
    said = run(f"s = m.posted(s, {{id: 'x'.repeat(16)}}, {NOW}); s = m.heard(s, {json.dumps(record)}, {NOW + 1})")
    assert (said["tone"], said["going"], said["words"]) == ("ready", False, "USA Game 02 is ready on desk")


@node
def test_a_refused_install_says_the_installers_last_line():
    record = {"state": "refused", "reason": "error: no space left on device"}
    said = run(f"s = m.posted(s, {{id: 'x'.repeat(16)}}, {NOW}); s = m.heard(s, {json.dumps(record)}, {NOW + 1})")
    assert (said["tone"], said["going"]) == ("failed", False)
    assert said["words"] == "desk did not install USA Game 02: error: no space left on device"


@node
def test_a_post_that_failed_says_why():
    said = run(f"s = m.posted(s, new Error('desk does not run n64'), {NOW})")
    assert (said["state"], said["words"]) == ("refused", "desk did not install USA Game 02: desk does not run n64")
    said = run(f"s = m.posted(s, null, {NOW})")
    assert said["words"] == "desk did not install USA Game 02: the request did not reach the GOTG service"


@node
def test_ten_quiet_minutes_is_stopped_answering_and_news_resets_the_clock():
    posted = f"s = m.posted(s, {{id: 'x'.repeat(16)}}, {NOW})"
    assert run(posted, NOW + 600_000)["going"] is True
    late = run(posted, NOW + 600_001)
    assert (late["going"], late["tone"]) == (False, "failed")
    assert late["words"] == "desk stopped answering about USA Game 02"
    # The same word again, garbage or a failed read is no news; a new word is.
    same = f"{posted}; s = m.heard(s, {{state: 'pending', reason: ''}}, {NOW + 300_000})"
    same += f"; s = m.heard(s, null, {NOW + 1})"
    assert run(same, NOW + 600_001)["going"] is False
    news = f"{posted}; s = m.heard(s, {{state: 'claimed', reason: 'downloading 1%'}}, {NOW + 300_000})"
    assert run(news, NOW + 600_001)["going"] is True


@node
def test_a_finished_install_hears_nothing_more():
    record = {"state": "ended", "reason": "installed on desk"}
    steps = (
        f"s = m.posted(s, {{id: 'x'.repeat(16)}}, {NOW}); s = m.heard(s, {json.dumps(record)}, {NOW + 1});"
        f" s = m.heard(s, {{state: 'claimed', reason: 'late'}}, {NOW + 2})"
    )
    assert run(steps)["state"] == "ended"


@node
def test_the_variant_travels_with_the_install():
    prelude = f"const s = m.begun('desk', 'xboxseries/gta_vi', 'GTA VI', {NOW}, 'vodka');"
    assert js(INSTALL, "s.variant", prelude) == "vodka"


@node
def test_install_targets_are_own_live_hosts_that_run_it_lack_it_and_are_not_the_cluster(mocked):
    hosts = as_admin(mocked, f"/stream/hosts?game={LACKS}")[1]["hosts"]
    names = [x["name"] for x in js(INSTALL, f"m.targets({json.dumps(hosts)})")]
    # Busy, locked and unreachable hosts still take an install into their inbox.
    assert names == ["attic", "den", "desk", "laptop"]
    having = as_admin(mocked, f"/stream/hosts?game={GAME}")[1]["hosts"]
    assert js(INSTALL, f"m.targets({json.dumps(having)})") == []


@node
def test_install_targets_lack_the_build_chosen_not_just_the_plain_game(mocked):
    hosts = as_admin(mocked, f"/stream/hosts?game={GAME}")[1]["hosts"]
    plain = [x["name"] for x in js(INSTALL, f"m.targets({json.dumps(hosts)})")]
    modded = [x["name"] for x in js(INSTALL, f"m.targets({json.dumps(hosts)}, 'emulate')")]
    # desk has both builds; the rest have only the plain game, so they install the mod.
    assert plain == []
    assert modded == ["attic", "den", "laptop"]


@node
def test_a_game_the_flake_has_only_as_mods_starts_on_its_first_mod():
    stream = STATIC / "js" / "stream.js"
    gta = [{"variant": "larp"}, {"variant": "vodka"}]
    assert js(stream, f"m.preferred({json.dumps(gta)})") == "larp"
    # A game with a plain entry, or none at all, starts on the plain game.
    assert js(stream, f"m.preferred({json.dumps([{'variant': ''}, {'variant': 'emulate'}])})") == ""
    assert js(stream, "m.preferred(null)") == ""


@node
def test_a_host_gone_quiet_is_no_target():
    host = {"name": "desk", "shared": False, "expires_at": 100, "protocol": 1}
    host["game"] = {"installed": False, "runnable": True}
    assert js(INSTALL, f"m.targets([{json.dumps(host)}], '', 200)") == []


# --- the page's wiring -------------------------------------------------------------


def test_the_page_posts_an_install_request_with_the_variant_slot():
    api = (STATIC / "js" / "api.js").read_text()
    assert 'body: { host, game, client: "browser", install: true, ...(variant ? { variant } : {}) }' in api
    detail = (STATIC / "js" / "views" / "detail.js").read_text()
    assert '`+ Install ${variant ? `${variant} ` : ""}on ${x.name}`' in detail
    # One "Mods:" choice in the game's menu names the build for Stream and Install on alike.
    assert "installRows(game, installs, pick.variant, changed)" in detail
    assert "targets(hosts, variant)" in detail
    assert "install(row.name, key, game.title, variant, changed);" in detail
    # The chooser's row installs the build its Mods: choice names.
    assert "machineRow(row, game, variant, changed)" in detail


# --- the mock plays #118's host ------------------------------------------------------


def test_the_mock_runs_an_install_to_installed_and_the_host_then_has_it(mocked):
    status, made = as_admin(
        mocked, "/stream/requests", "POST", {"host": "desk", "game": LACKS, "client": "browser", "install": True}
    )
    assert status == 200 and made["install"] is True and made["state"] == "pending"
    seen = [as_admin(mocked, f"/stream/requests/{made['id']}")[1] for _ in range(5)]
    assert [(r["state"], r["reason"]) for r in seen] == [
        ("claimed", "desk is starting the install"),
        ("claimed", "downloading 45% · 1.2 GB of 2.6 GB"),
        ("claimed", "building the emulator · 3 of 12"),
        ("ended", "installed on desk"),
        ("ended", "installed on desk"),
    ]
    desk = next(x for x in as_admin(mocked, f"/stream/hosts?game={LACKS}")[1]["hosts"] if x["name"] == "desk")
    assert desk["game"]["installed"] is True


def test_an_installed_mod_is_that_build_on_the_host_and_not_the_plain_game(mocked):
    body = {"host": "desk", "game": LACKS, "client": "browser", "install": True, "variant": "vodka"}
    made = as_admin(mocked, "/stream/requests", "POST", body)[1]
    for _ in range(4):
        as_admin(mocked, f"/stream/requests/{made['id']}")
    [desk] = [x for x in as_admin(mocked, f"/stream/hosts?game={LACKS}")[1]["hosts"] if x["name"] == "desk"]
    assert (desk["game"]["installed"], desk["game"]["installed_variants"]) == (False, ["vodka"])
    [desk] = [
        x for x in as_admin(mocked, f"/stream/hosts?game={LACKS}&variant=vodka")[1]["hosts"] if x["name"] == "desk"
    ]
    assert desk["game"]["installed"] is True


def test_the_mock_takes_an_install_on_a_busy_host_and_refuses_one_game(mocked):
    body = {"host": "laptop", "game": "n64/usa.game_03", "client": "browser", "install": True}
    status, made = as_admin(mocked, "/stream/requests", "POST", body)
    assert status == 200
    last = [as_admin(mocked, f"/stream/requests/{made['id']}")[1] for _ in range(4)][-1]
    assert (last["state"], last["reason"]) == ("refused", "error: no space left on device")
