"""Per-person tokens: minted once, hashed at rest, claimed exactly once.

An invite is a single-use claim code; claiming it mints the token and hands
the plaintext over exactly once — only SHA-256 hex ever reaches the disk,
which is enough at 256 bits of entropy (slow hashes exist for guessable
passwords, and these are not guessable). Claiming a name that already has a
live token revokes it: a second invite is a rotation, not a conflict. An
invite minted for a user alone is named at claim, `<user>-<machine>`.

The SQLite discipline is catalog.py's: one write connection under one lock,
a fresh read connection per operation, WAL.
"""

from __future__ import annotations

import hashlib
import re
import secrets
import sqlite3
import threading
import time
from collections.abc import Callable
from contextlib import contextmanager
from pathlib import Path

from ._db import connect

TOKEN_PREFIX = "gotg_"
INVITE_PREFIX = "gotgi_"
TOKEN_RE = re.compile(r"^gotg_[A-Za-z0-9_-]{40,50}$")
CODE_RE = re.compile(r"^gotgi_[A-Za-z0-9_-]{40,50}$")

# Names reach JSON listings, logs and the admin CLI; the shape is the
# platform slug's, sized for a person-and-device ("daniel-deck").
NAME_RE = re.compile(r"^[a-z0-9][a-z0-9_-]{0,31}$")
# The principals the service mints without this store.
RESERVED_NAMES = frozenset({"legacy", "indexer", "admin", "library", "stream"})

INVITE_TTL = 7 * 24 * 3600
LAST_USED_INTERVAL = 60

# A streamed session's token, `<user>-stream-<id>` (docs/streaming-plan.md).
# A day outlasts any sitting; the session revokes it when it ends.
STREAM_SESSION_TTL = 24 * 3600
# Bounds what a leaked host token can mint before somebody notices.
MAX_STREAM_SESSIONS = 8
STREAM_KIND = "-stream-"
STREAM_SESSION_RE = re.compile(r"-stream-[0-9a-f]{6}$")

# What the owner can allow a user beyond saves and the library, off until granted.
GRANTS = frozenset({"stream"})


# A sign-in allowlist entry: a login, a verified email, or "@domain".
SIGN_IN_RE = re.compile(r"^(?:[a-z0-9][a-z0-9_.-]{0,38}|[^@\s,]+@[^@\s,]+\.[^@\s,]+|@[^@\s,]+\.[^@\s,]+)$")
# The tokens a sign-in mints (routes_oauth._mint), as opposed to invited devices'.
SIGN_IN_KINDS = ("web", "cli", "play")


def sign_in_entry(value: object) -> str:
    """The stored form of an allowlist entry, or a ValueError whose message is the 400."""
    entry = value.strip().lower() if isinstance(value, str) else ""
    if len(entry) > 254 or not SIGN_IN_RE.match(entry):
        raise ValueError("an entry is a GitHub username, a verified email, or @domain")
    return entry


class _Sentinel:
    def __init__(self, label: str):
        self._label = label

    def __repr__(self) -> str:
        return self._label


# claim() outcomes that are not a token: the code was consumed or expired
# (410 — it existed, and reuse is worth logging), or it never existed (404).
Claimed = _Sentinel("Claimed")
Absent = _Sentinel("Absent")
# The machine name asked for is another user's live token (409).
Taken = _Sentinel("Taken")

_SCHEMA = """
CREATE TABLE IF NOT EXISTS tokens (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    user TEXT NOT NULL DEFAULT '',
    token_hash TEXT NOT NULL UNIQUE,
    display TEXT NOT NULL,
    created_at INTEGER NOT NULL,
    expires_at INTEGER,
    revoked_at INTEGER,
    last_used_at INTEGER
);
-- One live token per name; retired rows stay, because "when was the old
-- token last seen" is the question a rotation exists to answer. A *user*
-- spans names: daniel-desktop and daniel-deck both belong to daniel, which
-- is the grain saves are shared at.
CREATE UNIQUE INDEX IF NOT EXISTS tokens_live_name ON tokens(name) WHERE revoked_at IS NULL;
CREATE TABLE IF NOT EXISTS invites (
    id INTEGER PRIMARY KEY,
    name TEXT NOT NULL,
    user TEXT NOT NULL DEFAULT '',
    code_hash TEXT NOT NULL UNIQUE,
    created_at INTEGER NOT NULL,
    expires_at INTEGER NOT NULL,
    token_ttl INTEGER,
    claimed_at INTEGER
);
-- A grant is per user, so every token that user holds inherits it. Revoked
-- rows stay, as tokens' do: who could stream, and until when.
CREATE TABLE IF NOT EXISTS grants (
    id INTEGER PRIMARY KEY,
    user TEXT NOT NULL,
    "grant" TEXT NOT NULL,
    granted_at INTEGER NOT NULL,
    revoked_at INTEGER
);
CREATE UNIQUE INDEX IF NOT EXISTS grants_live ON grants(user, "grant") WHERE revoked_at IS NULL;
-- Who may sign in, beside GOTG_OIDC_ALLOWLIST: what admins add from /admin.
CREATE TABLE IF NOT EXISTS sign_ins (
    id INTEGER PRIMARY KEY,
    entry TEXT NOT NULL,
    added_by TEXT NOT NULL DEFAULT '',
    added_at INTEGER NOT NULL,
    removed_at INTEGER
);
CREATE UNIQUE INDEX IF NOT EXISTS sign_ins_live ON sign_ins(entry) WHERE removed_at IS NULL;
"""


def default_user(name: str) -> str:
    """The person half of a person-device name: daniel-desktop -> daniel."""
    return name.split("-", 1)[0]


class TooManySessions(Exception):
    """The user already holds MAX_STREAM_SESSIONS live session tokens."""


def stream_session_name(user: str, session: str) -> str:
    """`<user>-stream-<session>`, the user cut short to fit NAME_RE's 32 characters.

    The name is a label; the token's user column is what saves and revocation
    go by, so a shortened user loses nothing.
    """
    return f"{user[: 32 - len(STREAM_KIND) - len(session)]}{STREAM_KIND}{session}"


def is_stream_session(name: str) -> bool:
    return bool(STREAM_SESSION_RE.search(name))


def is_web_session(name: str, user: str) -> bool:
    """Whether `name` is the browser sign-in token `<user>-web-<6 hex>` that /auth/callback mints."""
    return bool(re.fullmatch(re.escape(user) + r"-web-[0-9a-f]{6}", name))


def machine_token_name(user: str, machine: str) -> str:
    """`<user>-<machine>`, or a ValueError whose message is the 400."""
    name = f"{user}-{machine}"
    if not NAME_RE.match(machine) or not NAME_RE.match(name) or name in RESERVED_NAMES:
        raise ValueError(f"a machine name is a-z, 0-9, - and _, at most {31 - len(user)} characters")
    # The shapes the service mints itself, which stream cleanup and sign-in go by.
    if is_stream_session(name) or is_web_session(name, user):
        raise ValueError(f"not a usable machine name: {machine!r}")
    return name


def _hash(value: str) -> str:
    return hashlib.sha256(value.encode()).hexdigest()


def mint_token(urlsafe: Callable[[int], str] = secrets.token_urlsafe) -> tuple[str, str]:
    token = TOKEN_PREFIX + urlsafe(32)
    display = f"{TOKEN_PREFIX}…{token[-4:]}"
    return token, display


def mint_code(urlsafe: Callable[[int], str] = secrets.token_urlsafe) -> str:
    return INVITE_PREFIX + urlsafe(32)


class TokenStore:
    def __init__(
        self,
        db: Path,
        clock: Callable[[], float] = time.time,
        token_urlsafe: Callable[[int], str] = secrets.token_urlsafe,
        token_hex: Callable[[int], str] = secrets.token_hex,
    ):
        self._clock = clock
        self._urlsafe = token_urlsafe
        self._hex = token_hex
        self.db = Path(db)
        self.db.parent.mkdir(parents=True, exist_ok=True)
        self._write_lock = threading.Lock()
        self._write = self._connect()
        with self._write_lock, self._write:
            self._write.executescript(_SCHEMA)
        self._migrate()
        self._migrate_users()

    def _migrate(self) -> None:
        # v1 declared tokens.name UNIQUE, which forced rotation to DELETE the
        # replaced row. SQLite cannot drop a column constraint in place, so
        # the one shape change is a rebuild — idempotent, and a no-op on any
        # store minted since.
        with self._write_lock, self._write:
            row = self._write.execute("SELECT sql FROM sqlite_master WHERE type='table' AND name='tokens'").fetchone()
            # v1's tell is the constraint on *name*; token_hash is UNIQUE in
            # every version, so matching bare "UNIQUE" would rebuild always.
            if row is None or "name TEXT NOT NULL UNIQUE" not in row["sql"]:
                return
            self._write.executescript(
                """
                ALTER TABLE tokens RENAME TO tokens_v1;
                CREATE TABLE tokens (
                    id INTEGER PRIMARY KEY,
                    name TEXT NOT NULL,
                    user TEXT NOT NULL DEFAULT '',
                    token_hash TEXT NOT NULL UNIQUE,
                    display TEXT NOT NULL,
                    created_at INTEGER NOT NULL,
                    expires_at INTEGER,
                    revoked_at INTEGER,
                    last_used_at INTEGER
                );
                INSERT INTO tokens (id, name, token_hash, display, created_at, expires_at, revoked_at, last_used_at)
                    SELECT * FROM tokens_v1;
                DROP TABLE tokens_v1;
                CREATE UNIQUE INDEX IF NOT EXISTS tokens_live_name
                    ON tokens(name) WHERE revoked_at IS NULL;
                """
            )

    def _migrate_users(self) -> None:
        # Rows minted before users existed carry '': backfilled from the
        # person-device naming convention the names already follow, so
        # daniel-desktop's saves land where daniel-deck's do.
        with self._write_lock, self._write:
            cols = {r["name"] for r in self._write.execute("PRAGMA table_info(tokens)")}
            if "user" not in cols:
                self._write.executescript(
                    "ALTER TABLE tokens ADD COLUMN user TEXT NOT NULL DEFAULT '';"
                    "ALTER TABLE invites ADD COLUMN user TEXT NOT NULL DEFAULT '';"
                )
            for table in ("tokens", "invites"):
                for row in self._write.execute(f"SELECT id, name FROM {table} WHERE user = ''").fetchall():  # noqa: S608
                    self._write.execute(
                        f"UPDATE {table} SET user = ? WHERE id = ?",  # noqa: S608
                        (default_user(row["name"]), row["id"]),
                    )

    def _connect(self) -> sqlite3.Connection:
        return connect(self.db)

    @contextmanager
    def _read(self):
        conn = self._connect()
        try:
            yield conn
        finally:
            conn.close()

    def mint_invite(
        self, name: str, ttl: float = INVITE_TTL, token_ttl: float | None = None, user: str | None = None
    ) -> str:
        """A claim code. With no name (`""`) the claimer names the machine."""
        if name == "" and not user:
            raise ValueError("an invite with no name needs a user")
        if name and (not NAME_RE.match(name) or name in RESERVED_NAMES):
            raise ValueError(f"not a usable token name: {name!r}")
        user = default_user(name) if user is None else user
        if not NAME_RE.match(user) or user in RESERVED_NAMES:
            raise ValueError(f"not a usable user name: {user!r}")
        code = mint_code(self._urlsafe)
        now = self._clock()
        # token_ttl rides the invite row: people get non-expiring tokens by
        # default — revocation is the control — but an invite can carry one.
        with self._write_lock, self._write:
            self._write.execute(
                "INSERT INTO invites (name, user, code_hash, created_at, expires_at, token_ttl)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (name, user, _hash(code), int(now), int(now + ttl), None if token_ttl is None else int(token_ttl)),
            )
        return code

    def peek(self, code: str):
        """What an open invite would claim, spending nothing: `{user, name,
        expires_at}` (name "" when the claimer names the machine), or
        Claimed / Absent as claim() says them."""
        if not CODE_RE.match(code):
            return Absent
        with self._read() as conn:
            row = conn.execute(
                "SELECT name, user, expires_at, claimed_at FROM invites WHERE code_hash = ?", (_hash(code),)
            ).fetchone()
        if row is None:
            return Absent
        if row["claimed_at"] is not None or row["expires_at"] <= int(self._clock()):
            return Claimed
        return {"user": row["user"], "name": row["name"], "expires_at": row["expires_at"]}

    def claim(self, code: str, machine: str | None = None):
        """Exactly-once: the UPDATE carries the whole predicate, and consuming
        the invite, retiring the name's old token and inserting the new one
        are one transaction — a crash cannot burn a code without minting.

        `machine` names the token of an invite minted without a name. A bad or
        missing one is a ValueError, another user's live name is Taken, and
        neither spends the code."""
        # Shape check before the write lock: claiming is unauthenticated, and
        # junk that cannot match a code would serialize against real claims.
        if not CODE_RE.match(code):
            return Absent
        now = int(self._clock())
        code_hash = _hash(code)
        token, display = mint_token(self._urlsafe)
        with self._write_lock, self._write:
            invite = self._write.execute(
                "SELECT name, user, token_ttl FROM invites"
                " WHERE code_hash = ? AND claimed_at IS NULL AND expires_at > ?",
                (code_hash, now),
            ).fetchone()
            if invite is None:
                row = self._write.execute("SELECT 1 FROM invites WHERE code_hash = ?", (code_hash,)).fetchone()
                return Claimed if row else Absent
            name = invite["name"]
            if not name:
                if not machine:
                    raise ValueError("this invite is named by its machine: send a machine name")
                name = machine_token_name(invite["user"], machine)
                holder = self._write.execute(
                    "SELECT user FROM tokens WHERE name = ? AND revoked_at IS NULL", (name,)
                ).fetchone()
                if holder is not None and holder["user"] != invite["user"]:
                    return Taken
            # The predicate again: the lock is this process's, and the row is the arbiter.
            consumed = self._write.execute(
                "UPDATE invites SET claimed_at = ? WHERE code_hash = ? AND claimed_at IS NULL AND expires_at > ?",
                (now, code_hash, now),
            )
            if consumed.rowcount == 0:
                return Claimed

            # Retire, never delete: rotation must not erase the audit trail
            # of the token it replaces.
            self._write.execute(
                "UPDATE tokens SET revoked_at = ? WHERE name = ? AND revoked_at IS NULL",
                (now, name),
            )
            expires = None if invite["token_ttl"] is None else int(now + invite["token_ttl"])
            self._write.execute(
                "INSERT INTO tokens (name, user, token_hash, display, created_at, expires_at)"
                " VALUES (?, ?, ?, ?, ?, ?)",
                (name, invite["user"], _hash(token), display, now, expires),
            )
        return name, token

    def issue(self, name: str, user: str, ttl: float | None = None) -> str:
        """A token minted straight to a signed-in person, with no invite.

        Unlike a claim it never retires the name's live token: browser and device
        sessions get a name each, so a second login is not a logout elsewhere.
        """
        if not NAME_RE.match(name) or name in RESERVED_NAMES:
            raise ValueError(f"not a usable token name: {name!r}")
        if not NAME_RE.match(user) or user in RESERVED_NAMES:
            raise ValueError(f"not a usable user name: {user!r}")
        with self._write_lock, self._write:
            return self._insert(name, user, ttl)

    def _insert(self, name: str, user: str, ttl: float | None) -> str:
        now = int(self._clock())
        token, display = mint_token(self._urlsafe)
        self._write.execute(
            "INSERT INTO tokens (name, user, token_hash, display, created_at, expires_at) VALUES (?, ?, ?, ?, ?, ?)",
            (name, user, _hash(token), display, now, None if ttl is None else int(now + ttl)),
        )
        return token

    def issue_stream_session(self, user: str, ttl: float = STREAM_SESSION_TTL) -> tuple[str, str]:
        """A streamed session's own token for `user`: `(name, token)`.

        Counted and minted under one lock, so two sessions starting together
        cannot both take the last place under MAX_STREAM_SESSIONS.
        """
        if not NAME_RE.match(user) or user in RESERVED_NAMES:
            raise ValueError(f"not a usable user name: {user!r}")
        with self._write_lock, self._write:
            if len(self._stream_sessions(self._write, user)) >= MAX_STREAM_SESSIONS:
                raise TooManySessions(user)
            while True:
                name = stream_session_name(user, self._hex(3))
                try:
                    return name, self._insert(name, user, ttl)
                except sqlite3.IntegrityError:
                    continue  # that name is live already: draw again

    def stream_sessions(self, user: str) -> list[str]:
        """The names of `user`'s live session tokens."""
        with self._read() as conn:
            return self._stream_sessions(conn, user)

    def _stream_sessions(self, conn: sqlite3.Connection, user: str) -> list[str]:
        rows = conn.execute(
            "SELECT name FROM tokens WHERE user = ? AND revoked_at IS NULL"
            " AND (expires_at IS NULL OR expires_at > ?) AND name LIKE '%-stream-%' ORDER BY name",
            (user, int(self._clock())),
        ).fetchall()
        return [r["name"] for r in rows if is_stream_session(r["name"])]

    def verify(self, token: str) -> str | None:
        now = self._clock()
        with self._read() as conn:
            row = conn.execute(
                "SELECT name, expires_at, revoked_at, last_used_at FROM tokens WHERE token_hash = ?",
                (_hash(token),),
            ).fetchone()
        if row is None or row["revoked_at"] is not None:
            return None
        if row["expires_at"] is not None and row["expires_at"] <= now:
            return None
        last = row["last_used_at"]
        if last is None or now - last >= LAST_USED_INTERVAL:
            self._touch_last_used(row["name"], now)
        return row["name"]

    def _touch_last_used(self, name: str, now: float) -> None:
        # The throttle predicate rides the UPDATE: concurrent verifies at a
        # window boundary would otherwise each pay the write.
        with self._write_lock, self._write:
            self._write.execute(
                "UPDATE tokens SET last_used_at = ? WHERE name = ? AND (last_used_at IS NULL OR last_used_at <= ?)",
                (int(now), name, int(now) - LAST_USED_INTERVAL),
            )

    def revoke(self, name: str) -> bool:
        """Closes outstanding invites too: an unclaimed invite mints a
        replacement and retires the live token as it does it, so leaving one
        open would let a leaked link outlive the revocation that answered it."""
        now = int(self._clock())
        with self._write_lock, self._write:
            holder = self._write.execute(
                "SELECT user FROM tokens WHERE name = ? AND revoked_at IS NULL", (name,)
            ).fetchone()
            tokens = self._write.execute(
                "UPDATE tokens SET revoked_at = ? WHERE name = ? AND revoked_at IS NULL",
                (now, name),
            )
            invites = self._write.execute(
                "UPDATE invites SET claimed_at = ? WHERE name = ? AND claimed_at IS NULL AND expires_at > ?",
                (now, name, now),
            )
            # Any of the user's machine-named invites could mint this name again.
            if holder is not None:
                self._write.execute(
                    "UPDATE invites SET claimed_at = ? WHERE name = '' AND user = ? AND claimed_at IS NULL"
                    " AND expires_at > ?",
                    (now, holder["user"], now),
                )
            return tokens.rowcount > 0 or invites.rowcount > 0

    def cancel_invite(self, invite_id: int) -> bool:
        """Close one open invite by its listed id; False when none was open."""
        now = int(self._clock())
        with self._write_lock, self._write:
            done = self._write.execute(
                "UPDATE invites SET claimed_at = ? WHERE id = ? AND claimed_at IS NULL AND expires_at > ?",
                (now, invite_id, now),
            )
            return done.rowcount > 0

    def user_for(self, name: str) -> str | None:
        """The user a live token's name belongs to — the saves namespace."""
        with self._read() as conn:
            row = conn.execute("SELECT user FROM tokens WHERE name = ? AND revoked_at IS NULL", (name,)).fetchone()
        return row["user"] if row else None

    def grant(self, user: str, grant: str) -> bool:
        """Allow `user` `grant`; False when they already held it."""
        _check_grant(user, grant)
        with self._write_lock, self._write:
            done = self._write.execute(
                'INSERT OR IGNORE INTO grants (user, "grant", granted_at) VALUES (?, ?, ?)',
                (user, grant, int(self._clock())),
            )
            return done.rowcount > 0

    def revoke_grant(self, user: str, grant: str) -> bool:
        """Withdraw it; False when they did not hold it.

        Taking `stream` also revokes the user's live session tokens: those
        sessions were started under the grant, and a host must not keep using them.
        """
        _check_grant(user, grant)
        now = int(self._clock())
        with self._write_lock, self._write:
            done = self._write.execute(
                'UPDATE grants SET revoked_at = ? WHERE user = ? AND "grant" = ? AND revoked_at IS NULL',
                (now, user, grant),
            )
            if grant == "stream":
                for name in self._stream_sessions(self._write, user):
                    self._write.execute(
                        "UPDATE tokens SET revoked_at = ? WHERE name = ? AND revoked_at IS NULL", (now, name)
                    )
            return done.rowcount > 0

    def has_grant(self, user: str, grant: str) -> bool:
        with self._read() as conn:
            row = conn.execute(
                'SELECT 1 FROM grants WHERE user = ? AND "grant" = ? AND revoked_at IS NULL', (user, grant)
            ).fetchone()
        return row is not None

    def grants(self) -> list[dict]:
        """Every live grant, by user."""
        with self._read() as conn:
            rows = conn.execute(
                'SELECT user, "grant", granted_at FROM grants WHERE revoked_at IS NULL ORDER BY user, "grant"'
            ).fetchall()
        return [dict(r) for r in rows]

    def sign_ins(self) -> list[dict]:
        """The allowlist entries admins added, oldest first."""
        with self._read() as conn:
            rows = conn.execute(
                "SELECT entry, added_by, added_at FROM sign_ins WHERE removed_at IS NULL ORDER BY added_at, id"
            ).fetchall()
        return [dict(r) for r in rows]

    def allow_sign_in(self, entry: str, added_by: str = "") -> bool:
        """Add an entry; False when it was already there."""
        entry = sign_in_entry(entry)
        with self._write_lock, self._write:
            done = self._write.execute(
                "INSERT OR IGNORE INTO sign_ins (entry, added_by, added_at) VALUES (?, ?, ?)",
                (entry, added_by, int(self._clock())),
            )
            return done.rowcount > 0

    def remove_sign_in(self, entry: str) -> bool:
        """Remove an entry; False when it was not there."""
        entry = sign_in_entry(entry)
        with self._write_lock, self._write:
            done = self._write.execute(
                "UPDATE sign_ins SET removed_at = ? WHERE entry = ? AND removed_at IS NULL",
                (int(self._clock()), entry),
            )
            return done.rowcount > 0

    def revoke_sign_ins(self, user: str) -> list[str]:
        """End every live token `user` got by signing in; invited devices keep theirs."""
        pattern = re.compile(re.escape(user) + r"-(?:" + "|".join(SIGN_IN_KINDS) + r")-[0-9a-f]{6}")
        now = int(self._clock())
        with self._write_lock, self._write:
            names = [
                r["name"]
                for r in self._write.execute(
                    "SELECT name FROM tokens WHERE user = ? AND revoked_at IS NULL", (user,)
                ).fetchall()
                if pattern.fullmatch(r["name"])
            ]
            for name in names:
                self._write.execute(
                    "UPDATE tokens SET revoked_at = ? WHERE name = ? AND revoked_at IS NULL", (now, name)
                )
        return names

    def invites(self) -> list[dict]:
        """The invites still open: unclaimed, uncancelled, unexpired. Never a
        code -- only its hash is kept, and not that either here."""
        now = int(self._clock())
        with self._read() as conn:
            rows = conn.execute(
                "SELECT id, name, user, created_at, expires_at FROM invites"
                " WHERE claimed_at IS NULL AND expires_at > ? ORDER BY created_at",
                (now,),
            ).fetchall()
        return [dict(r) for r in rows]

    def tokens(self) -> list[dict]:
        with self._read() as conn:
            rows = conn.execute(
                "SELECT name, user, display, created_at, expires_at, revoked_at, last_used_at FROM tokens ORDER BY name"
            ).fetchall()
        return [dict(r) for r in rows]


def _check_grant(user: str, grant: str) -> None:
    if grant not in GRANTS:
        raise ValueError(f"no such grant: {grant!r}")
    if not NAME_RE.match(user) or user in RESERVED_NAMES:
        raise ValueError(f"not a usable user name: {user!r}")
