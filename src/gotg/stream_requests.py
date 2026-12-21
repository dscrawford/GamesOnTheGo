"""Per-game stream requests and a host's inbox (docs/streaming-per-game.md §2-§4).

A client asks for a game on a host; the host claims the oldest live request when
Moonlight starts its "GOTG game" app, and reports how it goes. What has to reach
a host outside a stream -- a pairing PIN, an install -- waits in its inbox, which
the host long-polls. Each is delivered once. Kept in the registry's database.
"""

from __future__ import annotations

import re
import secrets
import sqlite3
import threading
import time
from collections.abc import Callable
from pathlib import Path

from ._db import connect

APP = "GOTG game"
UNCLAIMED = 60
PIN_TTL = 60
# How long a request is still readable after its last change, so a client can
# read how it ended; also the end of a claimed one whose host died without a word.
KEPT = 24 * 3600
MAX_PENDING = 8
MAX_PINS = 4
INBOX_WAIT = 25
# A second service process sharing the database cannot notify this one's
# waiters, so a long-poll looks again this often whatever happens here.
RECHECK = 1.0
MAX_TEXT = 64
MAX_REASON = 200
# A client reconnecting with new stream settings asks its host to keep the game this long at most.
MAX_HOLD = 30

STATES = ("pending", "claimed", "playing", "ended", "refused")
# The host reports forward only; claimed and playing may repeat to change the reason
# (an install's progress). A client cancels a pending request with ended.
NEXT = {
    "pending": ("ended", "refused"),
    "claimed": ("claimed", "playing", "ended", "refused"),
    "playing": ("playing", "ended"),
}
NOT_CLAIMED = f"no host claimed it within {UNCLAIMED} s"

ID_RE = re.compile(r"^[0-9a-f]{16}$")
PIN_RE = re.compile(r"^[0-9]{4}$")

_SCHEMA = """
CREATE TABLE IF NOT EXISTS stream_requests (
    id TEXT PRIMARY KEY,
    user TEXT NOT NULL,
    host_owner TEXT NOT NULL,
    host TEXT NOT NULL,
    game TEXT NOT NULL,
    variant TEXT,
    version TEXT,
    client TEXT NOT NULL,
    install INTEGER NOT NULL,
    state TEXT NOT NULL,
    reason TEXT NOT NULL DEFAULT '',
    created_at INTEGER NOT NULL,
    updated_at INTEGER NOT NULL,
    hold_until INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS stream_requests_by_host ON stream_requests (host, state, created_at);
CREATE TABLE IF NOT EXISTS stream_pins (
    user TEXT NOT NULL,
    host_owner TEXT NOT NULL,
    host TEXT NOT NULL,
    pin TEXT NOT NULL,
    client TEXT NOT NULL,
    created_at INTEGER NOT NULL
);
"""


class TooMany(Exception):
    """The user holds the most live requests or PINs allowed."""


def text(value: object, field: str, limit: int = MAX_TEXT, required: bool = False) -> str | None:
    """An optional short printable string; a ValueError's message is the 400."""
    if value is None and not required:
        return None
    if not isinstance(value, str) or not value or len(value) > limit or not value.isprintable():
        raise ValueError(f"{field} is printable text up to {limit} characters")
    return value


def _record(row: sqlite3.Row) -> dict:
    return {
        "id": row["id"],
        "user": row["user"],
        "host": row["host"],
        "game": row["game"],
        "variant": row["variant"],
        "version": row["version"],
        "client": row["client"],
        "install": bool(row["install"]),
        "state": row["state"],
        "reason": row["reason"],
        "created_at": row["created_at"],
        "updated_at": row["updated_at"],
        "expires_at": row["created_at"] + UNCLAIMED,
        "hold_until": row["hold_until"],
    }


def _box(user: str | None, host_owner: str | None) -> tuple[str, str]:
    """Whose items a host takes: its user's, or with the cluster's token, every shared host's."""
    if (user is None) == (host_owner is None):
        raise ValueError("a host reads as its user or as the shared owner, one of them")
    return ("user", user) if user is not None else ("host_owner", host_owner)


class RequestStore:
    def __init__(self, db: Path, clock=time.time, new_id: Callable[[], str] | None = None):
        self._clock = clock
        self._new_id = new_id or (lambda: secrets.token_hex(8))
        self._lock = threading.Lock()
        self._arrived = threading.Condition()
        self._db = connect(Path(db))
        with self._lock, self._db:
            self._db.executescript(_SCHEMA)
            columns = {r["name"] for r in self._db.execute("PRAGMA table_info(stream_requests)")}
            if "hold_until" not in columns:
                self._db.execute("ALTER TABLE stream_requests ADD COLUMN hold_until INTEGER NOT NULL DEFAULT 0")

    def _now(self) -> int:
        return int(self._clock())

    def _prune(self, now: int) -> None:
        self._db.execute(
            "UPDATE stream_requests SET state = 'refused', reason = ?, updated_at = created_at + ?"
            " WHERE state = 'pending' AND created_at + ? < ?",
            (NOT_CLAIMED, UNCLAIMED, UNCLAIMED, now),
        )
        self._db.execute("DELETE FROM stream_requests WHERE updated_at + ? < ?", (KEPT, now))
        self._db.execute("DELETE FROM stream_pins WHERE created_at + ? < ?", (PIN_TTL, now))

    def _wake(self) -> None:
        with self._arrived:
            self._arrived.notify_all()

    def create(
        self,
        user: str,
        host_owner: str,
        host: str,
        game: str,
        client: str,
        variant: str | None = None,
        version: str | None = None,
        install: bool = False,
    ) -> dict:
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            (pending,) = self._db.execute(
                "SELECT count(*) FROM stream_requests WHERE user = ? AND state = 'pending'", (user,)
            ).fetchone()
            if pending >= MAX_PENDING:
                raise TooMany
            row = self._db.execute(
                "INSERT INTO stream_requests (id, user, host_owner, host, game, variant, version, client, install,"
                " state, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?) RETURNING *",
                (self._new_id(), user, host_owner, host, game, variant, version, client, int(install), now, now),
            ).fetchone()
        self._wake()
        return _record(row)

    def get(self, request_id: str) -> tuple[dict, str] | None:
        """A request and its host's owner, or None."""
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            row = self._db.execute("SELECT * FROM stream_requests WHERE id = ?", (request_id,)).fetchone()
        return None if row is None else (_record(row), row["host_owner"])

    def claim(self, host: str, user: str | None = None, host_owner: str | None = None) -> dict | None:
        """The oldest live request to stream on this host, now claimed; None for none.
        Installs are not streams: they arrive through the inbox."""
        column, value = _box(user, host_owner)
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            row = self._db.execute(
                "UPDATE stream_requests SET state = 'claimed', updated_at = ? WHERE id = ("
                f" SELECT id FROM stream_requests WHERE {column} = ? AND host = ? AND state = 'pending'"
                " AND install = 0 ORDER BY created_at, rowid LIMIT 1) RETURNING *",
                (now, value, host),
            ).fetchone()
        return None if row is None else _record(row)

    def advance(self, request_id: str, state: str, reason: str) -> dict:
        """Move a request on; a ValueError says why it cannot (the 409)."""
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            row = self._db.execute("SELECT state FROM stream_requests WHERE id = ?", (request_id,)).fetchone()
            if row is None:
                raise LookupError(request_id)
            if state not in NEXT.get(row["state"], ()):
                raise ValueError(f"a request that is {row['state']} cannot become {state}")
            row = self._db.execute(
                "UPDATE stream_requests SET state = ?, reason = ?, updated_at = ? WHERE id = ? RETURNING *",
                (state, reason, now, request_id),
            ).fetchone()
        return _record(row)

    def hold(self, request_id: str, seconds: int) -> dict:
        """Ask the host to keep a live request's game <seconds> with no client watching; 0 lets go."""
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            row = self._db.execute("SELECT state FROM stream_requests WHERE id = ?", (request_id,)).fetchone()
            if row is None:
                raise LookupError(request_id)
            if row["state"] not in ("claimed", "playing"):
                raise ValueError(f"a request that is {row['state']} has no game to hold")
            row = self._db.execute(
                "UPDATE stream_requests SET hold_until = ? WHERE id = ? RETURNING *",
                (now + seconds if seconds else 0, request_id),
            ).fetchone()
        return _record(row)

    def pair(self, user: str, host_owner: str, host: str, pin: str, client: str) -> int:
        """Leave a PIN for the host to enter; when it lapses."""
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            (held,) = self._db.execute("SELECT count(*) FROM stream_pins WHERE user = ?", (user,)).fetchone()
            if held >= MAX_PINS:
                raise TooMany
            self._db.execute(
                "INSERT INTO stream_pins (user, host_owner, host, pin, client, created_at) VALUES (?, ?, ?, ?, ?, ?)",
                (user, host_owner, host, pin, client, now),
            )
        self._wake()
        return now + PIN_TTL

    def _take(self, column: str, value: str, host: str) -> dict:
        now = self._now()
        with self._lock, self._db:
            self._prune(now)
            pins = self._db.execute(
                f"DELETE FROM stream_pins WHERE {column} = ? AND host = ? RETURNING *", (value, host)
            ).fetchall()
            installs = self._db.execute(
                "UPDATE stream_requests SET state = 'claimed', updated_at = ?"
                f" WHERE {column} = ? AND host = ? AND state = 'pending' AND install = 1 RETURNING *",
                (now, value, host),
            ).fetchall()
        return {
            "pair": [
                {"pin": p["pin"], "client": p["client"], "user": p["user"], "expires_at": p["created_at"] + PIN_TTL}
                for p in sorted(pins, key=lambda p: p["created_at"])
            ],
            "install": [_record(r) for r in sorted(installs, key=lambda r: r["created_at"])],
        }

    def inbox(self, host: str, wait: float, user: str | None = None, host_owner: str | None = None) -> dict:
        """What waits for this host, taken; when nothing does, wait up to `wait` seconds for it."""
        column, value = _box(user, host_owner)
        deadline = time.monotonic() + max(0.0, min(wait, INBOX_WAIT))
        while True:
            items = self._take(column, value, host)
            left = deadline - time.monotonic()
            if items["pair"] or items["install"] or left <= 0:
                return items
            with self._arrived:
                self._arrived.wait(min(left, RECHECK))
