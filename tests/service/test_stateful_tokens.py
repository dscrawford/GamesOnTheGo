"""The token store against a model: invites, claims, revocation, expiry, sessions and grants in any order."""

from __future__ import annotations

import shutil
import sqlite3
import tempfile
from dataclasses import dataclass
from pathlib import Path

from harness import FakeClock, SeededIds, replay
from hypothesis import strategies as st
from hypothesis.stateful import RuleBasedStateMachine, invariant, precondition, rule

from gotg.tokens import (
    INVITE_TTL,
    MAX_STREAM_SESSIONS,
    STREAM_SESSION_TTL,
    Absent,
    Claimed,
    TokenStore,
    TooManySessions,
    is_stream_session,
)

NAMES = ("alice-deck", "alice-desk", "bob-deck")
USERS = ("alice", "bob")
TTLS = (None, 0, 1, 60, 3600)


@dataclass
class Token:
    name: str
    user: str
    plaintext: str
    created_at: int
    expires_at: int | None
    revoked: bool = False

    def live(self, now: int) -> bool:
        # The bound is closed: a token is refused at the second it expires.
        return not self.revoked and (self.expires_at is None or self.expires_at > now)


@dataclass
class Invite:
    name: str
    user: str
    code: str
    expires_at: int
    token_ttl: int | None
    closed: bool = False


class TokensMachine(RuleBasedStateMachine):
    def __init__(self):
        super().__init__()
        self.root = Path(tempfile.mkdtemp(prefix="gotg-tokens-"))
        self.clock = FakeClock()
        ids = SeededIds(0)
        self.store = TokenStore(self.root / "tokens.db", clock=self.clock, token_urlsafe=ids.urlsafe, token_hex=ids.hex)
        self.tokens: list[Token] = []
        self.invites: list[Invite] = []
        self.grants: set[tuple[str, str]] = set()

    def teardown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    @property
    def now(self) -> int:
        return int(self.clock())

    def _unrevoked(self, name: str) -> list[Token]:
        return [t for t in self.tokens if t.name == name and not t.revoked]

    def _sessions(self, user: str) -> list[Token]:
        return [t for t in self.tokens if t.user == user and is_stream_session(t.name) and t.live(self.now)]

    # --- invites ------------------------------------------------------------

    @rule(name=st.sampled_from(NAMES), ttl=st.sampled_from([1, 60, INVITE_TTL]), token_ttl=st.sampled_from(TTLS))
    def mint_invite(self, name, ttl, token_ttl):
        code = self.store.mint_invite(name, ttl=ttl, token_ttl=token_ttl)
        assert code not in {i.code for i in self.invites}
        user = name.split("-")[0]
        self.invites.append(Invite(name, user, code, self.now + ttl, token_ttl))

    # Off-by-ones live at the second an invite expires: a claim may first wait for it.
    @precondition(lambda self: self.invites)
    @rule(data=st.data(), at=st.sampled_from([None, -1, 0, 1]))
    def claim(self, data, at):
        invite = data.draw(st.sampled_from(self.invites), label="invite")
        if at is not None:
            self.clock.advance(max(0, invite.expires_at + at - self.now))
        got = self.store.claim(invite.code)
        if invite.closed or invite.expires_at <= self.now:
            assert got is Claimed
            return
        name, token = got
        assert name == invite.name
        invite.closed = True
        for old in self._unrevoked(name):
            old.revoked = True
        expires = None if invite.token_ttl is None else self.now + invite.token_ttl
        self.tokens.append(Token(name, invite.user, token, self.now, expires))

    # `claim` reaches a used invite only by chance; exactly-once gets its own rule.
    @precondition(lambda self: any(i.closed for i in self.invites))
    @rule(data=st.data())
    def claim_a_used_invite(self, data):
        invite = data.draw(st.sampled_from([i for i in self.invites if i.closed]), label="used invite")
        assert self.store.claim(invite.code) is Claimed

    @rule(code=st.sampled_from(["", "gotgi_" + "x" * 43, "gotg_" + "x" * 43]))
    def claim_garbage(self, code):
        assert self.store.claim(code) is Absent

    # --- tokens -------------------------------------------------------------

    @rule(name=st.sampled_from(NAMES), ttl=st.sampled_from(TTLS))
    def issue(self, name, ttl):
        user = name.split("-")[0]
        try:
            token = self.store.issue(name, user, ttl)
        except sqlite3.IntegrityError:
            # One unrevoked row per name, expired or not: issuing never retires one.
            assert self._unrevoked(name)
            return
        assert not self._unrevoked(name)
        self.tokens.append(Token(name, user, token, self.now, None if ttl is None else self.now + ttl))

    @rule(name=st.sampled_from([*NAMES, "nobody"]))
    def revoke(self, name):
        tokens = self._unrevoked(name)
        invites = [i for i in self.invites if i.name == name and not i.closed and i.expires_at > self.now]
        assert self.store.revoke(name) == bool(tokens or invites)
        for t in tokens:
            t.revoked = True
        for i in invites:
            i.closed = True

    @precondition(lambda self: any(is_stream_session(t.name) and not t.revoked for t in self.tokens))
    @rule(data=st.data())
    def revoke_a_session(self, data):
        session = data.draw(st.sampled_from([t for t in self.tokens if is_stream_session(t.name) and not t.revoked]))
        self.revoke(session.name)

    @rule(user=st.sampled_from(USERS))
    def issue_stream_session(self, user):
        live = self._sessions(user)
        try:
            name, token = self.store.issue_stream_session(user)
        except TooManySessions:
            assert len(live) >= MAX_STREAM_SESSIONS
            return
        assert len(live) < MAX_STREAM_SESSIONS
        assert is_stream_session(name) and name.startswith(user)
        assert not self._unrevoked(name)
        self.tokens.append(Token(name, user, token, self.now, self.now + STREAM_SESSION_TTL))

    # --- grants -------------------------------------------------------------

    @rule(user=st.sampled_from(USERS))
    def grant(self, user):
        assert self.store.grant(user, "stream") == ((user, "stream") not in self.grants)
        self.grants.add((user, "stream"))

    @rule(user=st.sampled_from(USERS))
    def revoke_grant(self, user):
        assert self.store.revoke_grant(user, "stream") == ((user, "stream") in self.grants)
        self.grants.discard((user, "stream"))
        for t in self._sessions(user):
            t.revoked = True

    @rule(seconds=st.sampled_from([0, 1, 59, 60, 3600, STREAM_SESSION_TTL, INVITE_TTL]))
    def tick(self, seconds):
        self.clock.advance(seconds)

    # --- invariants ---------------------------------------------------------

    @invariant()
    def verify_is_the_model_exactly(self):
        for t in self.tokens:
            assert self.store.verify(t.plaintext) == (t.name if t.live(self.now) else None), t

    @invariant()
    def at_most_one_unrevoked_token_per_name(self):
        for name in {t.name for t in self.tokens}:
            assert len(self._unrevoked(name)) <= 1

    @invariant()
    def sessions_never_pass_the_cap(self):
        for user in USERS:
            listed = self.store.stream_sessions(user)
            assert listed == sorted(t.name for t in self._sessions(user))
            assert len(listed) <= MAX_STREAM_SESSIONS

    # Whole-store reads as rules: checked at random points, at a fraction of an invariant's cost.
    @rule()
    def listings_are_the_model(self):
        got = [(t["name"], t["user"], t["created_at"], t["expires_at"], t["revoked_at"] is not None)
               for t in self.store.tokens()]  # fmt: skip
        want = [(t.name, t.user, t.created_at, t.expires_at, t.revoked) for t in self.tokens]
        assert sorted(got, key=repr) == sorted(want, key=repr)
        assert sorted((i["name"], i["expires_at"]) for i in self.store.invites()) == sorted(
            (i.name, i.expires_at) for i in self.invites if not i.closed and i.expires_at > self.now
        )
        assert {(g["user"], g["grant"]) for g in self.store.grants()} == self.grants
        for user in USERS:
            assert self.store.has_grant(user, "stream") == ((user, "stream") in self.grants)

    @rule()
    def no_plaintext_reaches_the_disk(self):
        on_disk = b"".join(p.read_bytes() for p in self.root.iterdir() if p.name.startswith("tokens.db"))
        for secret in [t.plaintext for t in self.tokens] + [i.code for i in self.invites]:
            assert secret.encode() not in on_disk


TestTokens = TokensMachine.TestCase


def test_tokens_replays_the_committed_failures():
    replay(TokensMachine)
