"""The saves store against a model: any sequence of pushes, forces, ticks and reads keeps it honest."""

from __future__ import annotations

import hashlib
import json
import shutil
import tempfile
import threading
import urllib.parse
from contextlib import ExitStack
from dataclasses import dataclass, field
from pathlib import Path

from harness import FakeClock, replay, world
from hypothesis import settings
from hypothesis import strategies as st
from hypothesis.stateful import RuleBasedStateMachine, invariant, precondition, rule

from gotg.contract import utc_now
from gotg.saves import SavesStore

KEEP = 3
USERS = ("alice", "bob")
ATTRS = ("env-n64", "env-gba")
# Few bodies, so the same bytes again, and a stale parent that is some older head, actually happen.
BODIES = [bytes([i]) * (i + 1) for i in range(6)]
DEVICES = ("", "deck", "desk")

keys = st.tuples(st.sampled_from(USERS), st.sampled_from(ATTRS))
bodies = st.sampled_from(BODIES)
devices = st.sampled_from(DEVICES)


def sha(body: bytes) -> str:
    return hashlib.sha256(body).hexdigest()


@dataclass
class Gen:
    generation: int
    hash: str
    parent: str
    size: int
    device: str
    written_at: str
    forced_over: int | None = None


@dataclass
class Model:
    gens: dict[tuple[str, str], list[Gen]] = field(default_factory=dict)
    # Every hash ever a head, per key: the pool a stale parent is drawn from.
    seen: dict[tuple[str, str], list[str]] = field(default_factory=dict)

    def head(self, key) -> Gen | None:
        return self.gens[key][-1] if self.gens.get(key) else None

    def kept(self, key) -> list[Gen]:
        return self.gens.get(key, [])[-KEEP:]


class StoreDriver:
    """The store itself."""

    def __init__(self, root: Path, clock: FakeClock):
        self.store = SavesStore(root / "saves", keep=KEEP, max_bytes=4096, clock=clock)

    def close(self) -> None:
        pass

    def save(self, user, attr, body, parent, device, force=False) -> tuple[int, dict]:
        published = self.store.save(user, attr, body, parent, device, force=force)
        return published.status, published.meta

    def meta(self, user, attr) -> dict | None:
        return self.store.meta(user, attr)

    def history(self, user, attr) -> list[dict]:
        return self.store.history(user, attr)

    def listing(self, user, known) -> list[dict]:
        return self.store.listing(user, known)


class HttpDriver:
    """The same calls as a client makes them, through the routes, as `<user>-deck`."""

    def __init__(self, root: Path, clock: FakeClock):
        self._stack = ExitStack()
        self.world = self._stack.enter_context(world(root, now=clock.now))
        self.world.saves.keep = KEEP
        self.clock = self.world.clock
        self.store = self.world.saves
        self.bearers = {user: self.world.token_for(f"{user}-deck", user) for user in USERS}

    def close(self) -> None:
        self._stack.close()

    def _call(self, method, path, user, **kwargs):
        status, _, body = self.world.served.call(method, path, token=self.bearers[user], **kwargs)
        return status, (json.loads(body) if body else None)

    def save(self, user, attr, body, parent, device, force=False):
        path = f"/saves/{attr}" + ("?force=1" if force else "")
        return self._call("PUT", path, user, body=body, headers={"X-Gotg-Parent": parent, "X-Gotg-Device": device})

    def meta(self, user, attr):
        status, body = self._call("GET", f"/saves/{attr}/meta", user)
        assert status in (200, 404), (status, body)
        return body if status == 200 else None

    def history(self, user, attr):
        status, body = self._call("GET", f"/saves/{attr}/history", user)
        assert status == 200, (status, body)
        return body["generations"]

    def listing(self, user, known):
        query = urllib.parse.urlencode({"known": ",".join(f"{a}:{h}" for a, h in known.items())}) if known else ""
        status, body = self._call("GET", "/saves" + (f"?{query}" if query else ""), user)
        assert status == 200, (status, body)
        return body["saves"]


class SavesMachine(RuleBasedStateMachine):
    driver_class: type = StoreDriver

    def __init__(self):
        super().__init__()
        self.root = Path(tempfile.mkdtemp(prefix="gotg-saves-"))
        self.clock = FakeClock()
        self.driver = self.driver_class(self.root, self.clock)
        self.clock = getattr(self.driver, "clock", self.clock)
        self.model = Model()

    def teardown(self):
        self.driver.close()
        shutil.rmtree(self.root, ignore_errors=True)

    # --- what the model says a push does ------------------------------------

    def _expect(self, key, body, parent, device, force) -> tuple[int, Gen]:
        head = self.model.head(key)
        if head is not None and sha(body) == head.hash:
            return 200, head
        if head is not None and not force and parent != head.hash:
            return 409, head
        gen = Gen(
            generation=(head.generation if head else 0) + 1,
            hash=sha(body),
            parent=head.hash if head else "",
            size=len(body),
            device=device,
            written_at=utc_now(self.clock()),
            forced_over=head.generation if head is not None and parent != head.hash else None,
        )
        return 200, gen

    def _push(self, key, body, parent, device, force=False):
        status, expected = self._expect(key, body, parent, device, force)
        got_status, meta = self.driver.save(*key, body, parent, device, force)
        assert got_status == status, (got_status, status, meta)
        assert_meta(meta, expected)
        head = self.model.head(key)
        if status == 200 and (head is None or expected.generation != head.generation):
            self.model.gens.setdefault(key, []).append(expected)
            self.model.seen.setdefault(key, []).append(expected.hash)

    # --- rules --------------------------------------------------------------

    @rule(key=keys, body=bodies, device=devices)
    def push_from_head(self, key, body, device):
        head = self.model.head(key)
        self._push(key, body, head.hash if head else "", device)

    @rule(key=keys, body=bodies, device=devices, data=st.data())
    def push_stale(self, key, body, device, data):
        head = self.model.head(key)
        pool = [h for h in self.model.seen.get(key, []) if head is None or h != head.hash]
        parent = data.draw(st.sampled_from([*pool, "", "0" * 64, "not-a-hash"]), label="parent")
        if head is not None and parent == head.hash:
            parent = "0" * 64
        self._push(key, body, parent, device)

    @rule(key=keys, body=bodies, device=devices, from_head=st.booleans())
    def push_forced(self, key, body, device, from_head):
        head = self.model.head(key)
        parent = head.hash if (head and from_head) else "f" * 64
        self._push(key, body, parent, device, force=True)

    @precondition(lambda self: any(self.model.gens.values()))
    @rule(data=st.data())
    def push_same_again(self, data):
        key = data.draw(st.sampled_from(sorted(k for k, v in self.model.gens.items() if v)), label="key")
        head = self.model.head(key)
        saves = self.root / "saves"
        before = sorted((p.relative_to(saves).as_posix(), p.stat().st_mtime_ns) for p in saves.rglob("*"))
        body = next(b for b in BODIES if sha(b) == head.hash)
        self._push(key, body, head.parent, "other")
        assert sorted((p.relative_to(saves).as_posix(), p.stat().st_mtime_ns) for p in saves.rglob("*")) == before

    @rule(seconds=st.sampled_from([0, 1, 59, 3600, 86_400 * 400]))
    def tick(self, seconds):
        self.clock.advance(seconds)

    # --- invariants ---------------------------------------------------------

    @invariant()
    def head_matches_model(self):
        for user in USERS:
            for attr in ATTRS:
                head = self.model.head((user, attr))
                meta = self.driver.meta(user, attr)
                if head is None:
                    assert meta is None
                else:
                    assert_meta(meta, head)

    @invariant()
    def generations_increase_and_are_never_reused(self):
        for gens in self.model.gens.values():
            numbers = [g.generation for g in gens]
            assert numbers == list(range(1, len(numbers) + 1))

    @invariant()
    def retention_keeps_the_newest_and_always_the_head(self):
        for (user, attr), gens in self.model.gens.items():
            gen_dir = self.root / "saves" / user / attr / "gen"
            names = sorted(p.name for p in gen_dir.iterdir())
            assert [int(n[:6]) for n in names] == [g.generation for g in gens[-KEEP:]]
            assert not any(n.endswith(".part") for n in names)
            head = gens[-1]
            assert f"{head.generation:06d}-{head.hash[:12]}.tar.zst" in names

    # Reads as rules, not invariants: checked often, at random points, at a fraction of the cost.
    @rule()
    def history_agrees_with_the_files(self):
        for user in USERS:
            for attr in ATTRS:
                kept = self.model.kept((user, attr))
                history = self.driver.history(user, attr)
                assert [(h["generation"], h["hash"], h["device"], h["written_at"]) for h in history] == [
                    (g.generation, g.hash, g.device, g.written_at) for g in reversed(kept)
                ]
                assert [h["current"] for h in history] == [i == 0 for i in range(len(history))]

    @rule()
    def listing_says_where_each_copy_stands(self):
        for user in USERS:
            attrs = [a for a in ATTRS if self.model.head((user, a))]
            listed = self.driver.listing(user, {})
            assert [e["attr"] for e in listed] == sorted(attrs)
            assert all(e["sync"] is None for e in listed)
            # Every hash each copy has held, plus one never pushed; a listing per round asks one per attr.
            candidates = {a: sorted({*self.model.seen[(user, a)], "0" * 64}) for a in attrs}
            for round_ in range(max((len(c) for c in candidates.values()), default=0)):
                known = {a: c[round_] for a, c in candidates.items() if round_ < len(c)}
                for entry in self.driver.listing(user, known):
                    key, mine = (user, entry["attr"]), known.get(entry["attr"])
                    if mine is None:
                        assert entry["sync"] is None
                        continue
                    kept = self.model.kept(key)
                    head = self.model.head(key).hash
                    want = "in_sync" if mine == head else "behind" if mine in {g.hash for g in kept} else "diverged"
                    overwritten = sorted(g.forced_over for g in kept if g.forced_over is not None)
                    assert entry["sync"] == want, (mine, entry)
                    assert entry["overwritten_generations"] == overwritten
                    assert entry["has_conflict"] == (bool(overwritten) or want == "diverged")
                    assert entry["generations"] == len(kept)

    @invariant()
    def users_are_disjoint(self):
        saves = self.root / "saves"
        present = {p.name for p in saves.iterdir()} if saves.is_dir() else set()
        assert present <= {u for (u, _), gens in self.model.gens.items() if gens}
        for user in present:
            assert {p.name for p in (saves / user).iterdir()} == {
                a for (u, a), gens in self.model.gens.items() if u == user and gens
            }


def assert_meta(meta: dict, gen: Gen) -> None:
    want = {
        "generation": gen.generation,
        "hash": gen.hash,
        "parent": gen.parent,
        "size": gen.size,
        "device": gen.device,
        "written_at": gen.written_at,
        "bundle": f"gen/{gen.generation:06d}-{gen.hash[:12]}.tar.zst",
    }
    assert {k: meta.get(k) for k in want} == want, meta
    assert meta.get("forced_over") == gen.forced_over, meta


TestSaves = SavesMachine.TestCase


def test_saves_replays_the_committed_failures():
    replay(SavesMachine)


class SavesOverHttp(SavesMachine):
    driver_class = HttpDriver


TestSavesHttp = SavesOverHttp.TestCase
TestSavesHttp.settings = settings(max_examples=30, stateful_step_count=20)


def race(store: SavesStore, parent: str, pushers: int) -> list:
    """`pushers` threads released together, each pushing its own bytes on `parent`."""
    barrier = threading.Barrier(pushers)
    results: list = [None] * pushers

    def push(i: int) -> None:
        barrier.wait()
        results[i] = store.save("alice", "env-n64", f"from {i}".encode(), parent, f"d{i}")

    threads = [threading.Thread(target=push, args=(i,)) for i in range(pushers)]
    for t in threads:
        t.start()
    for t in threads:
        t.join()
    return results


def test_racing_pushes_from_one_parent_publish_exactly_one(tmp_path):
    """One 200 and N-1 409s carrying the winner, for every interleaving the scheduler picks."""
    pushers = 6
    for round_ in range(200):
        store = SavesStore(tmp_path / str(round_), keep=KEEP, clock=FakeClock())
        base = store.save("alice", "env-n64", b"base", "", "desk").meta
        results = race(store, base["hash"], pushers)
        winners = [r for r in results if r.status == 200]
        assert sorted(r.status for r in results) == [200] + [409] * (pushers - 1)
        head = store.meta("alice", "env-n64")
        assert head == winners[0].meta
        assert all(r.meta == head for r in results)
        assert head["generation"] == 2
