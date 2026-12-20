"""A user's machines: reports, asks, outcomes, and who can ask whose machine."""

from __future__ import annotations

import json

import pytest
from harness import send, serve

from gotg.machines import MachineStore, parse_outcome, parse_report
from gotg.service.app import Config
from gotg.tokens import TokenStore

ADMIN = "admin-token"
STREAM = "stream-token"
OLD = "a" * 40
NEW = "b" * 40


class Clock:
    def __init__(self, now: float = 1_000_000):
        self.now = now

    def __call__(self) -> float:
        return self.now


@pytest.fixture
def clock():
    return Clock()


@pytest.fixture
def machines(tmp_path, clock):
    return MachineStore(db=tmp_path / "machines.db", clock=clock)


@pytest.fixture
def people(tmp_path):
    tokens = TokenStore(db=tmp_path / "tokens.db")
    minted = {name: tokens.claim(tokens.mint_invite(name))[1] for name in ("alice-pc", "alice-deck", "bob-pc")}
    return tokens, minted


@pytest.fixture
def service(machines, people):
    config = Config(token="client-token", admin_token=ADMIN, stream_token=STREAM)
    with serve(config, machines=machines, token_store=people[0]) as server:
        yield server.url


def call(url, path, token, method="GET", body=None):
    data = None if body is None else (body if isinstance(body, bytes) else json.dumps(body).encode())
    status, _, raw = send(f"{url}{path}", method=method, token=token, body=data)
    return status, json.loads(raw) if raw else None


def report(url, token, rev=OLD, busy="", current=True, **extra):
    return call(url, "/machines/me", token, "POST", {"rev": rev, "current": current, "busy": busy, **extra})


def listing(url, token):
    status, body = call(url, "/machines", token)
    assert status == 200
    return {m["name"]: m for m in body["machines"]}


def test_a_machine_is_its_token_and_its_users_other_machines_see_it(service, people):
    t = people[1]
    status, record = report(service, t["alice-deck"])
    assert status == 200
    assert (record["owner"], record["name"], record["rev"]) == ("alice", "alice-deck", OLD)
    assert record["wanted"] is False and record["outcome"] is None
    report(service, t["alice-pc"], rev=NEW)
    seen = listing(service, t["alice-pc"])
    assert set(seen) == {"alice-pc", "alice-deck"}
    assert seen["alice-pc"]["self"] is True and seen["alice-deck"]["self"] is False
    assert listing(service, t["bob-pc"]) == {}


def test_a_report_cannot_name_another_machine(service, people):
    status, body = report(service, people[1]["alice-pc"], name="alice-deck")
    assert status == 400 and "name" in body["error"]


def test_ask_then_the_machine_hears_it_on_its_next_report_and_says_what_happened(service, people, clock):
    t = people[1]
    report(service, t["alice-deck"])
    status, asked = call(service, "/machines/alice-deck/update", t["alice-pc"], "POST")
    assert status == 200 and asked["wanted"] and asked["wanted_by"] == "alice-pc"

    clock.now += 300
    _, heard = report(service, t["alice-deck"], busy="game")
    assert heard["wanted"] is True
    call(service, "/machines/me/outcome", t["alice-deck"], "POST", {"state": "waiting", "reason": "in a game"})
    deck = listing(service, t["alice-pc"])["alice-deck"]
    assert deck["wanted"] and deck["outcome"]["state"] == "waiting" and deck["outcome"]["reason"] == "in a game"

    status, done = call(service, "/machines/me/outcome", t["alice-deck"], "POST", {"state": "updated", "rev": NEW})
    assert status == 200 and done["wanted"] is False and done["outcome"]["rev"] == NEW


def test_a_failure_clears_the_ask_so_it_is_not_retried_forever(service, people):
    t = people[1]
    report(service, t["alice-deck"])
    call(service, "/machines/alice-deck/update", t["alice-pc"], "POST")
    _, failed = call(
        service, "/machines/me/outcome", t["alice-deck"], "POST", {"state": "failed", "reason": "could not build"}
    )
    assert failed["wanted"] is False and failed["outcome"] == {
        "state": "failed", "rev": "", "reason": "could not build", "at": failed["outcome"]["at"],
    }  # fmt: skip
    _, again = call(service, "/machines/alice-deck/update", t["alice-pc"], "POST")
    assert again["wanted"] is True and again["outcome"] is None


def test_an_ask_carries_nothing_but_the_ask(service, people, machines):
    t = people[1]
    report(service, t["alice-deck"])
    for body in ({"rev": NEW}, {"command": "rm -rf ~"}, {"url": "github:evil/gotg"}, b"x"):
        status, error = call(service, "/machines/alice-deck/update", t["alice-pc"], "POST", body)
        assert status == 400, body
        assert "no body" in error["error"]
    (deck,) = machines.all()
    assert deck["wanted"] is False
    # Nothing the store keeps about an ask could hold a command or a place to build from.
    assert set(deck) == {
        "name", "owner", "rev", "current", "busy", "managed", "last_seen",
        "wanted", "wanted_by", "wanted_at", "outcome",
    }  # fmt: skip


def test_another_users_machine_answers_as_if_there_were_none(service, people):
    t = people[1]
    report(service, t["bob-pc"])
    mine = call(service, "/machines/nobody/update", t["alice-pc"], "POST")
    theirs = call(service, "/machines/bob-pc/update", t["alice-pc"], "POST")
    assert mine[0] == theirs[0] == 404
    assert call(service, "/machines/bob-pc", t["alice-pc"], "DELETE")[0] == 404
    assert listing(service, t["bob-pc"])["bob-pc"]["wanted"] is False


def test_a_machine_does_not_ask_itself(service, people):
    report(service, people[1]["alice-pc"])
    status, body = call(service, "/machines/alice-pc/update", people[1]["alice-pc"], "POST")
    assert status == 400 and "update self" in body["error"]


def test_the_cluster_reports_a_managed_machine_everybody_sees_and_nobody_asks(service, people):
    t = people[1]
    status, pod = call(
        service, "/machines/me", STREAM, "POST", {"rev": OLD, "current": True, "busy": "", "name": "pod"}
    )
    assert status == 200 and pod["managed"] is True and pod["owner"] == "stream"
    for who in ("alice-pc", "bob-pc"):
        seen = listing(service, t[who])
        assert seen["pod"]["managed"] is True and seen["pod"]["self"] is False
    # Its row is not any user's, so asking it is asking nobody's machine.
    assert call(service, "/machines/pod/update", t["alice-pc"], "POST")[0] == 404
    # The stream token reports, and does nothing else here.
    assert call(service, "/machines", STREAM)[0] == 403
    assert call(service, "/machines/pod/update", STREAM, "POST")[0] == 403


def test_a_managed_machine_refuses_an_ask(machines):
    machines.report("alice", "pod", parse_report({"rev": OLD, "current": True, "busy": ""}), managed=True)
    with pytest.raises(PermissionError):
        machines.ask("alice", "pod", "alice-pc")


def test_tokens_that_are_not_a_persons_device_have_no_machines(service):
    for token in ("client-token", ADMIN):
        status, _, _ = send(f"{service}/machines", token=token)
        assert status in (401, 403)


def test_an_outcome_before_any_report_is_a_404(service, people):
    status, _ = call(service, "/machines/me/outcome", people[1]["alice-pc"], "POST", {"state": "waiting"})
    assert status == 404


def test_forget_removes_your_own(service, people):
    t = people[1]
    report(service, t["alice-deck"])
    assert call(service, "/machines/alice-deck", t["alice-pc"], "DELETE")[0] == 200
    assert listing(service, t["alice-pc"]) == {}


def test_admin_lists_every_machine(service, people):
    report(service, people[1]["alice-pc"])
    report(service, people[1]["bob-pc"])
    status, body = call(service, "/admin/machines", ADMIN)
    assert status == 200
    assert [(m["owner"], m["name"]) for m in body["machines"]] == [("alice", "alice-pc"), ("bob", "bob-pc")]


@pytest.mark.parametrize(
    "body",
    [
        None,
        [],
        {"rev": "main", "current": True, "busy": ""},
        {"rev": OLD, "current": "yes", "busy": ""},
        {"rev": OLD, "current": True, "busy": "sleeping"},
        {"rev": OLD, "current": True, "busy": "", "command": "x"},
    ],
)
def test_a_report_is_checked_field_by_field(body):
    with pytest.raises(ValueError):
        parse_report(body)


@pytest.mark.parametrize(
    "body",
    [
        {"state": "asked"},
        {"state": "failed", "reason": "x" * 201},
        {"state": "failed", "reason": "line\nbreak"},
        {"state": "updated", "rev": "HEAD"},
    ],
)
def test_an_outcome_is_checked_field_by_field(body):
    with pytest.raises(ValueError):
        parse_outcome(body)


def test_without_a_store_machines_is_a_503(people):
    config = Config(token="client-token", admin_token=ADMIN)
    with serve(config, token_store=people[0]) as server:
        assert send(f"{server.url}/machines", token=people[1]["alice-pc"])[0] == 503


def test_a_stream_session_is_not_a_machine(service, people, machines):
    # Every stream mints `<user>-stream-<id>`; listed, each was "behind" and
    # `gotg update` offered to update dozens of sessions long gone.
    tokens, t = people
    _, session = tokens.issue_stream_session("alice")
    status, record = report(service, session)
    assert status == 200
    assert record["wanted"] is False
    report(service, t["alice-pc"])
    assert set(listing(service, t["alice-pc"])) == {"alice-pc"}


def test_sessions_recorded_before_are_not_listed(machines):
    machines.report("alice", "alice-stream-05eb85", parse_report({"rev": OLD, "current": True, "busy": ""}))
    machines.report("alice", "alice-pc", parse_report({"rev": OLD, "current": True, "busy": ""}))
    assert [m["name"] for m in machines.visible("alice")] == ["alice-pc"]
