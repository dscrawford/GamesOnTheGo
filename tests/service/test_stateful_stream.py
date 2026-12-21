"""Stream hosts and requests against a model: beats, expiry, claims, holds and PINs in any order."""

from __future__ import annotations

import shutil
import tempfile
from dataclasses import dataclass
from pathlib import Path

from harness import FakeClock, SeededIds, replay
from hypothesis import strategies as st
from hypothesis.stateful import RuleBasedStateMachine, invariant, precondition, rule

from gotg.hosts import SHARED_OWNER, TTL, HostStore, parse_host
from gotg.stream_requests import KEPT, MAX_HOLD, MAX_PENDING, MAX_PINS, NEXT, NOT_CLAIMED, PIN_TTL, UNCLAIMED, TooMany

USERS = ("alice", "bob")
OWNERS = (*USERS, SHARED_OWNER)
HOSTS = ("desk", "den")
GAME = "n64/usa.the_legend_of_zelda"
STATES = ("claimed", "playing", "ended", "refused")


@dataclass
class Host:
    registered_at: int
    last_seen: int
    busy: str


@dataclass
class Request:
    id: str
    user: str
    host_owner: str
    host: str
    install: bool
    created_at: int
    updated_at: int
    order: int
    state: str = "pending"
    reason: str = ""
    hold_until: int = 0


@dataclass
class Pin:
    user: str
    host_owner: str
    host: str
    pin: str
    created_at: int


def box(owner: str) -> dict:
    """How a host of `owner` reads its requests: as its user, or the cluster as the shared owner."""
    return {"host_owner": SHARED_OWNER} if owner == SHARED_OWNER else {"user": owner}


class StreamMachine(RuleBasedStateMachine):
    def __init__(self):
        super().__init__()
        self.root = Path(tempfile.mkdtemp(prefix="gotg-stream-"))
        self.clock = FakeClock(1_000_000)
        ids = SeededIds(0)
        self.store = HostStore(self.root / "hosts.db", clock=self.clock, new_id=lambda: ids.hex(8))
        self.hosts: dict[tuple[str, str], Host] = {}
        self.requests: dict[str, Request] = {}
        self.gone: set[str] = set()
        self.pins: list[Pin] = []
        self.made = 0

    def teardown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    @property
    def now(self) -> int:
        return int(self.clock())

    def _prune(self) -> None:
        """What every store call does first, in the store's order."""
        now = self.now
        for r in self.requests.values():
            if r.state == "pending" and r.created_at + UNCLAIMED < now:
                r.state, r.reason, r.updated_at = "refused", NOT_CLAIMED, r.created_at + UNCLAIMED
        for rid in [rid for rid, r in self.requests.items() if r.updated_at + KEPT < now]:
            self.gone.add(rid)
            del self.requests[rid]
        self.pins = [p for p in self.pins if p.created_at + PIN_TTL >= now]

    def _live(self, key) -> bool:
        host = self.hosts.get(key)
        return host is not None and host.last_seen + TTL >= self.now

    def _owned(self, owner: str, host: str):
        column = "host_owner" if owner == SHARED_OWNER else "user"
        return lambda item: getattr(item, column) == owner and item.host == host

    # --- hosts --------------------------------------------------------------

    # Off-by-ones live at the second a host expires: a beat may first wait for it.
    @rule(
        owner=st.sampled_from(OWNERS),
        name=st.sampled_from(HOSTS),
        busy=st.sampled_from(["", "zelda"]),
        at=st.sampled_from([None, -1, 0, 1]),
    )
    def beat(self, owner, name, busy, at):
        if at is not None and (owner, name) in self.hosts:
            self.clock.advance(max(0, self.hosts[owner, name].last_seen + TTL + at - self.now))
        asked = {"name": name, "backend": "sunshine", "address": "192.168.0.10", "port": 47989, "gpu": "x"}
        record = self.store.beat(owner, parse_host({**asked, "capacity": 1, "busy": busy}), v2=True)
        key = (owner, name)
        if not self._live(key):
            self.hosts[key] = Host(self.now, self.now, busy)
        else:
            self.hosts[key].last_seen, self.hosts[key].busy = self.now, busy
        assert (record["registered_at"], record["last_seen"], record["busy"]) == (
            self.hosts[key].registered_at,
            self.now,
            busy,
        )

    @rule(owner=st.sampled_from(OWNERS), name=st.sampled_from(HOSTS))
    def delete(self, owner, name):
        assert self.store.delete(owner, name) == self._live((owner, name))
        self.hosts.pop((owner, name), None)

    @rule(seconds=st.sampled_from([0, 1, UNCLAIMED, PIN_TTL + 1, TTL, TTL + 1, KEPT, KEPT + UNCLAIMED + 1]))
    def tick(self, seconds):
        self.clock.advance(seconds)

    # --- requests -----------------------------------------------------------

    @rule(
        user=st.sampled_from(USERS),
        shared=st.booleans(),
        host=st.sampled_from(HOSTS),
        install=st.booleans(),
    )
    def create(self, user, shared, host, install):
        self._prune()
        owner = SHARED_OWNER if shared else user
        pending = sum(r.user == user and r.state == "pending" for r in self.requests.values())
        try:
            made = self.store.requests.create(user, owner, host, GAME, "deck", install=install)
        except TooMany:
            assert pending >= MAX_PENDING
            return
        assert pending < MAX_PENDING
        assert made["id"] not in self.requests and made["id"] not in self.gone
        self.made += 1
        self.requests[made["id"]] = Request(made["id"], user, owner, host, install, self.now, self.now, self.made)

    @rule(owner=st.sampled_from(OWNERS), host=st.sampled_from(HOSTS))
    def claim(self, owner, host):
        self._prune()
        mine = self._owned(owner, host)
        waiting = sorted(
            (r for r in self.requests.values() if mine(r) and r.state == "pending" and not r.install),
            key=lambda r: (r.created_at, r.order),
        )
        got = self.store.requests.claim(host, **box(owner))
        if not waiting:
            assert got is None
            return
        assert got is not None and got["id"] == waiting[0].id
        waiting[0].state, waiting[0].updated_at = "claimed", self.now

    @rule(owner=st.sampled_from(OWNERS), host=st.sampled_from(HOSTS))
    def inbox(self, owner, host):
        self._prune()
        mine = self._owned(owner, host)
        installs = [r for r in self.requests.values() if mine(r) and r.state == "pending" and r.install]
        pins = [p for p in self.pins if mine(p)]
        got = self.store.requests.inbox(host, 0, **box(owner))
        assert sorted(i["id"] for i in got["install"]) == sorted(r.id for r in installs)
        assert sorted((p["pin"], p["user"]) for p in got["pair"]) == sorted((p.pin, p.user) for p in pins)
        for r in installs:
            r.state, r.updated_at = "claimed", self.now
        self.pins = [p for p in self.pins if not mine(p)]

    @precondition(lambda self: self.requests or self.gone)
    @rule(data=st.data(), state=st.sampled_from(STATES), at=st.sampled_from([None, -1, 0, 1]))
    def advance(self, data, state, at):
        rid = data.draw(st.sampled_from(sorted([*self.requests, *self.gone])), label="request")
        if at is not None and rid in self.requests:
            # The second a finished request is forgotten.
            self.clock.advance(max(0, self.requests[rid].updated_at + KEPT + at - self.now))
        self._prune()
        request = self.requests.get(rid)
        try:
            got = self.store.requests.advance(rid, state, f"to {state}")
        except LookupError:
            assert request is None
            return
        except ValueError:
            assert request is not None and state not in NEXT.get(request.state, ())
            return
        assert request is not None and state in NEXT.get(request.state, ())
        request.state, request.reason, request.updated_at = state, f"to {state}", self.now
        assert got["state"] == state

    @precondition(lambda self: self.requests)
    @rule(data=st.data(), seconds=st.sampled_from([0, 1, MAX_HOLD]))
    def hold(self, data, seconds):
        self._prune()
        rid = data.draw(st.sampled_from(sorted(self.requests)), label="request")
        request = self.requests.get(rid)
        try:
            got = self.store.requests.hold(rid, seconds)
        except LookupError:
            assert request is None
            return
        except ValueError:
            assert request is not None and request.state not in ("claimed", "playing")
            return
        assert request is not None and request.state in ("claimed", "playing")
        request.hold_until = self.now + seconds if seconds else 0
        assert got["hold_until"] == request.hold_until

    @rule(
        user=st.sampled_from(USERS),
        shared=st.booleans(),
        host=st.sampled_from(HOSTS),
        pin=st.sampled_from(["1111", "2222"]),
    )
    def pair(self, user, shared, host, pin):
        self._prune()
        owner = SHARED_OWNER if shared else user
        held = sum(p.user == user for p in self.pins)
        try:
            lapses = self.store.requests.pair(user, owner, host, pin, "deck")
        except TooMany:
            assert held >= MAX_PINS
            return
        assert held < MAX_PINS and lapses == self.now + PIN_TTL
        self.pins.append(Pin(user, owner, host, pin, self.now))

    # --- invariants ---------------------------------------------------------

    @invariant()
    def a_host_is_visible_exactly_while_beating_and_only_to_whom_it_should_be(self):
        for user in USERS:
            want = sorted(
                (k for k in self.hosts if k[0] in (user, SHARED_OWNER) and self._live(k)),
                key=lambda k: (k[0] == SHARED_OWNER, k[1]),
            )
            got = self.store.visible(user, v2=True)
            assert [(h["owner"], h["name"]) for h in got] == want
            for h in got:
                model = self.hosts[(h["owner"], h["name"])]
                assert (h["registered_at"], h["last_seen"], h["busy"]) == (
                    model.registered_at,
                    model.last_seen,
                    model.busy,
                )
        assert sorted((h["owner"], h["name"]) for h in self.store.all()) == sorted(
            k for k in self.hosts if self._live(k)
        )

    @invariant()
    def every_request_reads_as_the_model_and_a_pruned_one_never_returns(self):
        self._prune()
        for rid, request in self.requests.items():
            found = self.store.requests.get(rid)
            assert found is not None, rid
            record, owner = found
            assert owner == request.host_owner
            assert (record["state"], record["reason"], record["updated_at"], record["hold_until"]) == (
                request.state,
                request.reason,
                request.updated_at,
                request.hold_until,
            )
        for rid in self.gone:
            assert self.store.requests.get(rid) is None


TestStream = StreamMachine.TestCase


def test_stream_replays_the_committed_failures():
    replay(StreamMachine)
